/* =============================================================================
   04_live_demo_incremental.sql  -  the on-stage incremental + data-quality demo
   -----------------------------------------------------------------------------
   Prerequisites: 01_bootstrap.sql run and one successful 'build --target prod'
   (history 2026-09-12 .. 2026-12-09 in MARTS).
   Reset for another rehearsal:
     CALL CEDAR_SAFFRON_DB.DATAGEN.RESET_TO_BASELINE();
     EXECUTE DBT PROJECT ... ARGS = 'build --target prod --full-refresh';

   Incremental models re-process MAX(business_date) minus lookback_days (3).
   Watch LAST_WRITTEN_BY_DBT: only days inside the window get a new timestamp.
   ============================================================================= */

USE ROLE CEDAR_DBT_ROLE;
USE WAREHOUSE CEDAR_TRANSFORM_WH;
USE SCHEMA CEDAR_SAFFRON_DB.DBT_OPS;   -- home for the session's temporary DEMO_DAILY view

-- "What changed" view: one row per business date
CREATE OR REPLACE TEMPORARY VIEW DEMO_DAILY AS
SELECT business_date,
       SUM(transactions)                                       AS transactions,
       SUM(net_sales)                                          AS net_sales,
       ROUND(SUM(net_sales) / NULLIF(SUM(transactions), 0), 2) AS average_check,
       MAX(dbt_updated_at)                                     AS last_written_by_dbt
FROM CEDAR_SAFFRON_DB.MARTS.AGG_STORE_DAILY
GROUP BY business_date;

SELECT * FROM DEMO_DAILY ORDER BY business_date DESC LIMIT 10;      -- BEFORE

-- -----------------------------------------------------------------------------
-- ACT 1 - a new trading day lands from all 12 stores (POS, app, marketplaces, loyalty)
-- -----------------------------------------------------------------------------
CALL CEDAR_SAFFRON_DB.DATAGEN.GENERATE_TRADING('2026-12-10'::DATE, '2026-12-10'::DATE, 'LIVE');

EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod';

SELECT * FROM DEMO_DAILY ORDER BY business_date DESC LIMIT 10;
-- Dec 10 appears. The window was Dec 06..Dec 09 (max 09 minus 3 days): those days
-- were re-merged (new timestamp); older days kept theirs = MERGE, not rebuild.

-- -----------------------------------------------------------------------------
-- ACT 2 - Chicago Loop's POS-03 was offline on Dec 08; its checks sync now
--         (inside the 3-day window)
-- -----------------------------------------------------------------------------
SELECT net_sales, transactions FROM DEMO_DAILY WHERE business_date = '2026-12-08';   -- note these

CALL CEDAR_SAFFRON_DB.DATAGEN.GENERATE_TRADING('2026-12-08'::DATE, '2026-12-08'::DATE, 'LATE_SYNC', 'S005', 45);

EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod';

SELECT net_sales, transactions FROM DEMO_DAILY WHERE business_date = '2026-12-08';   -- +45 checks, corrected in place

-- -----------------------------------------------------------------------------
-- ACT 3 - a terminal in Boston was offline for weeks; checks from Nov 20 sync now
--         (outside the window: the trade-off of incremental processing)
-- -----------------------------------------------------------------------------
SELECT net_sales, transactions FROM DEMO_DAILY WHERE business_date = '2026-11-20';

CALL CEDAR_SAFFRON_DB.DATAGEN.GENERATE_TRADING('2026-11-20'::DATE, '2026-11-20'::DATE, 'LATE_SYNC', 'S003', 30);

EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod';

SELECT net_sales, transactions FROM DEMO_DAILY WHERE business_date = '2026-11-20';   -- unchanged

-- Fix option A: widen the window for one run
EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod --vars "{lookback_days: 30}"';
-- (If the --vars quoting is rejected in your account, use option B.)
-- Fix option B: rebuild from scratch
-- EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
--   ARGS = 'build --target prod --full-refresh';

SELECT net_sales, transactions FROM DEMO_DAILY WHERE business_date = '2026-11-20';   -- +30 checks

-- -----------------------------------------------------------------------------
-- ACT 4 - bad data is stopped before it reaches the marts
-- A store rang a new limited-time item before the menu master was updated
-- (PLU-1010 does not exist). It would have no category and no food cost, and the
-- check no longer reconciles. Two tests fail; every model downstream is SKIPPED.
-- -----------------------------------------------------------------------------
INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDER_LINES
SELECT order_id || '-99', order_id, 99, 'PLU-1010', 1, 6.95, ARRAY_CONSTRUCT(), 0, 6.95, SYSDATE()
FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS
WHERE store_id = 'S001' AND business_date = '2026-12-10' AND order_status = 'COMPLETED'
LIMIT 1;

EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod';
-- Expect: relationships test on stg_pos__order_lines.item_id FAIL and
-- assert_pos_check_reconciles_to_lines FAIL; downstream models SKIP.
-- The statement itself errors because the dbt command failed - that is the point.

SELECT * FROM DEMO_DAILY ORDER BY business_date DESC LIMIT 3;      -- unchanged: bad data never landed

-- Clean up (or add PLU-1010 to the menu master and re-run)
DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDER_LINES WHERE item_id = 'PLU-1010';
