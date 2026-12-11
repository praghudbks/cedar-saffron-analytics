/* =============================================================================
   01_bootstrap.sql  -  Cedar & Saffron Kitchen: environment + realistic data
   -----------------------------------------------------------------------------
   Cedar & Saffron Kitchen is a FICTIONAL fast-casual Mediterranean chain used
   to show what our data platform ideas do for a restaurant brand.

   Run in Snowsight as a user holding ACCOUNTADMIN, top to bottom ("Run all").
   Re-runnable: objects use IF NOT EXISTS; RAW data is rebuilt deterministically
   (same numbers on every run), so rehearsals are repeatable.

   Creates
     Roles      CEDAR_DBT_ROLE      owns everything, dbt profile role
                CEDAR_ANALYST_ROLE  read-only consumer of MARTS (granted by dbt)
     Warehouse  CEDAR_TRANSFORM_WH
     Database   CEDAR_SAFFRON_DB
       RAW           landing tables, as each source system delivers them
       DATAGEN       data simulator (stands in for Fivetran/Snowpipe/webhooks)
       STAGING, INTERMEDIATE, MARTS   prod dbt layers
       DEV, CI       dbt dev and pull-request targets
       DBT_OPS       DBT PROJECT objects + Tasks (logging enabled)

   Data generated (business dates 2026-09-12 .. 2026-12-09, 12 stores):
     ~360k POS orders, ~840k order lines, ~360k payments,
     ~820k digital-ordering webhook events, 30k loyalty members, points ledger.
   Expect the history load (section 6) to take a few minutes.
   ============================================================================= */

-- -----------------------------------------------------------------------------
-- 1. Roles, warehouse, account-level grants
-- -----------------------------------------------------------------------------
USE ROLE ACCOUNTADMIN;

CREATE ROLE IF NOT EXISTS CEDAR_DBT_ROLE
  COMMENT = 'Cedar & Saffron: owner of the analytics database and dbt profile role';
CREATE ROLE IF NOT EXISTS CEDAR_ANALYST_ROLE
  COMMENT = 'Cedar & Saffron: read-only access to MARTS';
GRANT ROLE CEDAR_DBT_ROLE     TO ROLE SYSADMIN;
GRANT ROLE CEDAR_ANALYST_ROLE TO ROLE CEDAR_DBT_ROLE;   -- engineers can test analyst access

SET my_user = CURRENT_USER();
GRANT ROLE CEDAR_DBT_ROLE TO USER IDENTIFIER($my_user);

CREATE WAREHOUSE IF NOT EXISTS CEDAR_TRANSFORM_WH
  WAREHOUSE_SIZE      = 'XSMALL'
  AUTO_SUSPEND        = 60
  AUTO_RESUME         = TRUE
  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Cedar & Saffron transformations (dbt profile AND scheduled Task)';

GRANT USAGE, OPERATE, MODIFY ON WAREHOUSE CEDAR_TRANSFORM_WH TO ROLE CEDAR_DBT_ROLE;
GRANT USAGE ON WAREHOUSE CEDAR_TRANSFORM_WH TO ROLE CEDAR_ANALYST_ROLE;
GRANT CREATE DATABASE ON ACCOUNT TO ROLE CEDAR_DBT_ROLE;
GRANT EXECUTE TASK    ON ACCOUNT TO ROLE CEDAR_DBT_ROLE;

-- -----------------------------------------------------------------------------
-- 2. Database and schemas
-- -----------------------------------------------------------------------------
USE ROLE CEDAR_DBT_ROLE;
USE WAREHOUSE CEDAR_TRANSFORM_WH;

CREATE DATABASE IF NOT EXISTS CEDAR_SAFFRON_DB
  COMMENT = 'Cedar & Saffron Kitchen analytics (fictional brand)';
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.RAW;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.DATAGEN;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.STAGING;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.INTERMEDIATE;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.MARTS;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.DEV;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.CI;
CREATE SCHEMA IF NOT EXISTS CEDAR_SAFFRON_DB.DBT_OPS;

GRANT USAGE ON DATABASE CEDAR_SAFFRON_DB       TO ROLE CEDAR_ANALYST_ROLE;
GRANT USAGE ON SCHEMA CEDAR_SAFFRON_DB.MARTS   TO ROLE CEDAR_ANALYST_ROLE;
GRANT USAGE ON SCHEMA CEDAR_SAFFRON_DB.DEV     TO ROLE CEDAR_ANALYST_ROLE;

-- -----------------------------------------------------------------------------
-- 3. RAW landing tables (one block per source system)
--    *_utc columns are UTC wall-clock time, _loaded_at = when the row landed.
-- -----------------------------------------------------------------------------
USE SCHEMA CEDAR_SAFFRON_DB.RAW;

-- Reference data (store master, menu master) --------------------------------
CREATE OR REPLACE TABLE RAW_STORES (
    store_id          VARCHAR(10),
    store_name        VARCHAR(100),
    city              VARCHAR(60),
    state_code        VARCHAR(2),
    region            VARCHAR(30),
    timezone          VARCHAR(40),
    store_format      VARCHAR(20),     -- URBAN | SUBURBAN | DRIVE_THRU
    open_date         DATE,
    seat_count        NUMBER(4,0),
    drive_thru_lanes  NUMBER(2,0),
    tax_rate          NUMBER(6,5),     -- illustrative combined sales-tax rate
    _loaded_at        TIMESTAMP_NTZ
);

CREATE OR REPLACE TABLE RAW_MENU_ITEMS (
    item_id           VARCHAR(12),     -- PLU code
    item_name         VARCHAR(100),
    category          VARCHAR(30),
    list_price        NUMBER(10,2),    -- current in-store price
    food_cost         NUMBER(10,2),    -- theoretical ingredient cost per unit
    is_active         BOOLEAN,
    is_limited_time   BOOLEAN,
    launched_on       DATE,
    _loaded_at        TIMESTAMP_NTZ
);

-- POS (point of sale) ----------------------------------------------------------
CREATE OR REPLACE TABLE RAW_POS_ORDERS (
    order_id          VARCHAR(30),     -- store-businessdate-check number
    store_id          VARCHAR(10),
    business_date     DATE,
    terminal_id       VARCHAR(40),
    order_source      VARCHAR(20),     -- COUNTER | KIOSK | DRIVE_THRU | APP | WEB | DOORDASH | UBER_EATS | GRUBHUB
    fulfillment_type  VARCHAR(20),     -- DINE_IN | TAKEOUT | DRIVE_THRU | PICKUP | DELIVERY
    opened_at_utc     TIMESTAMP_NTZ,
    closed_at_utc     TIMESTAMP_NTZ,
    guest_count       NUMBER(3,0),
    order_status      VARCHAR(20),     -- COMPLETED | VOIDED | REFUNDED
    loyalty_member_id VARCHAR(10),
    discount_type     VARCHAR(30),
    subtotal_amount   NUMBER(12,2),    -- sum of line gross amounts
    discount_amount   NUMBER(12,2),
    tax_amount        NUMBER(12,2),
    tip_amount        NUMBER(12,2),
    total_amount      NUMBER(12,2),
    refund_amount     NUMBER(12,2),
    _loaded_at        TIMESTAMP_NTZ
);

CREATE OR REPLACE TABLE RAW_POS_ORDER_LINES (
    order_line_id     VARCHAR(40),
    order_id          VARCHAR(30),
    line_number       NUMBER(3,0),
    item_id           VARCHAR(12),
    quantity          NUMBER(4,0),
    unit_price        NUMBER(10,2),    -- price actually charged (price at sale)
    modifiers         ARRAY,           -- [{"modifier": "...", "price": n}]
    modifier_amount   NUMBER(10,2),
    line_gross_amount NUMBER(12,2),
    _loaded_at        TIMESTAMP_NTZ
);

CREATE OR REPLACE TABLE RAW_POS_PAYMENTS (
    payment_id        VARCHAR(40),
    order_id          VARCHAR(30),
    tender_type       VARCHAR(30),
    card_brand        VARCHAR(20),
    amount            NUMBER(12,2),
    tip_amount        NUMBER(12,2),
    paid_at_utc       TIMESTAMP_NTZ,
    _loaded_at        TIMESTAMP_NTZ
);

-- Digital ordering platform + delivery marketplaces (webhook events) ----------
CREATE OR REPLACE TABLE RAW_DIGITAL_ORDER_EVENTS (
    event_id          VARCHAR(60),
    received_at       TIMESTAMP_NTZ,
    payload           VARIANT          -- raw JSON as delivered by the webhook
);

-- Loyalty programme -----------------------------------------------------------
CREATE OR REPLACE TABLE RAW_LOYALTY_MEMBERS (
    member_id         VARCHAR(10),
    enrolled_at_utc   TIMESTAMP_NTZ,
    home_store_id     VARCHAR(10),
    tier              VARCHAR(20),     -- MEMBER | GOLD | PLATINUM
    email_sha256      VARCHAR(64),     -- hashed identifier, never raw PII
    birth_month       NUMBER(2,0),
    marketing_opt_in  BOOLEAN,
    _loaded_at        TIMESTAMP_NTZ
);

CREATE OR REPLACE TABLE RAW_LOYALTY_POINTS (
    points_txn_id     VARCHAR(40),
    member_id         VARCHAR(10),
    order_id          VARCHAR(30),
    txn_type          VARCHAR(10),     -- EARN | REDEEM
    points            NUMBER(10,0),
    txn_at_utc        TIMESTAMP_NTZ,
    _loaded_at        TIMESTAMP_NTZ
);

-- -----------------------------------------------------------------------------
-- 4. Reference data
-- -----------------------------------------------------------------------------
INSERT INTO RAW_STORES VALUES
('S001','Midtown Manhattan','New York',  'NY','Northeast','America/New_York',   'URBAN',     '2019-04-15',48,0,0.08875,'2026-09-01 06:00:00'),
('S002','Williamsburg',     'Brooklyn',  'NY','Northeast','America/New_York',   'URBAN',     '2021-06-01',36,0,0.08875,'2026-09-01 06:00:00'),
('S003','Back Bay',         'Boston',    'MA','Northeast','America/New_York',   'URBAN',     '2020-09-10',40,0,0.07000,'2026-09-01 06:00:00'),
('S004','Paramus',          'Paramus',   'NJ','Northeast','America/New_York',   'SUBURBAN',  '2022-03-18',60,0,0.06625,'2026-09-01 06:00:00'),
('S005','The Loop',         'Chicago',   'IL','Midwest',  'America/Chicago',    'URBAN',     '2020-02-03',44,0,0.11750,'2026-09-01 06:00:00'),
('S006','Naperville',       'Naperville','IL','Midwest',  'America/Chicago',    'SUBURBAN',  '2023-05-22',64,0,0.08250,'2026-09-01 06:00:00'),
('S007','The Domain',       'Austin',    'TX','South',    'America/Chicago',    'SUBURBAN',  '2022-10-07',58,0,0.08250,'2026-09-01 06:00:00'),
('S008','Frisco',           'Frisco',    'TX','South',    'America/Chicago',    'DRIVE_THRU','2024-01-15',30,2,0.08250,'2026-09-01 06:00:00'),
('S009','LoDo',             'Denver',    'CO','Mountain', 'America/Denver',     'URBAN',     '2023-08-14',38,0,0.08810,'2026-09-01 06:00:00'),
('S010','Old Town',         'Scottsdale','AZ','Mountain', 'America/Phoenix',    'DRIVE_THRU','2025-10-20',32,2,0.08050,'2026-09-01 06:00:00'),
('S011','Irvine Spectrum',  'Irvine',    'CA','West',     'America/Los_Angeles','SUBURBAN',  '2021-11-12',62,0,0.07750,'2026-09-01 06:00:00'),
('S012','South Lake Union', 'Seattle',   'WA','West',     'America/Los_Angeles','URBAN',     '2026-11-05',42,0,0.10350,'2026-10-20 06:00:00');

-- Prices are CURRENT list prices. Mains rose by $0.50 on 2026-10-15. The POS
-- lines carry the price actually charged on the day.
INSERT INTO RAW_MENU_ITEMS VALUES
('PLU-1001','Chicken Shawarma Bowl',     'BOWLS',    13.45,3.95,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1002','Falafel Bowl',              'BOWLS',    12.45,2.85,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1003','Steak & Harissa Bowl',      'BOWLS',    15.25,5.10,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1004','Lamb Kofta Bowl',           'BOWLS',    14.95,4.85,TRUE, FALSE,'2021-03-01','2026-09-01 06:00:00'),
('PLU-1005','Spicy Chicken Grain Bowl',  'BOWLS',    13.95,3.95,TRUE, FALSE,'2022-06-01','2026-09-01 06:00:00'),
('PLU-1006','Roasted Veggie Bowl',       'BOWLS',    12.25,2.60,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1007','Salmon Bowl',               'BOWLS',    16.45,6.10,TRUE, FALSE,'2024-02-01','2026-09-01 06:00:00'),
('PLU-1008','Hot Honey Chicken Bowl',    'BOWLS',    14.45,4.20,TRUE, TRUE, '2026-11-03','2026-11-02 06:00:00'),
('PLU-1009','Watermelon Feta Bowl',      'BOWLS',    12.95,3.40,FALSE,TRUE, '2026-06-01','2026-09-01 06:00:00'),
('PLU-1101','Chicken Shawarma Pita',     'PITAS',    11.95,3.30,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1102','Falafel Wrap',              'PITAS',    10.95,2.40,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1103','Steak Pita',                'PITAS',    13.25,4.40,TRUE, FALSE,'2020-05-01','2026-09-01 06:00:00'),
('PLU-1104','Halloumi Wrap',             'PITAS',    11.75,3.20,TRUE, FALSE,'2023-04-01','2026-09-01 06:00:00'),
('PLU-1201','Mixed Grill Plate',         'PLATES',   18.95,6.80,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1202','Chicken Plate',             'PLATES',   15.95,4.90,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1203','Falafel Plate',             'PLATES',   14.45,3.40,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1301','Greek Salad',               'SALADS',   11.45,2.90,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1302','Fattoush Salad',            'SALADS',   11.95,2.80,TRUE, FALSE,'2021-03-01','2026-09-01 06:00:00'),
('PLU-1401','Kids Chicken & Rice',       'KIDS',      7.95,2.10,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-1402','Kids Pita Pizza',           'KIDS',      7.45,1.80,TRUE, FALSE,'2022-01-01','2026-09-01 06:00:00'),
('PLU-2001','Pita Chips & Hummus',       'SIDES',     4.95,1.10,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-2002','Za''atar Fries',            'SIDES',     4.45,0.95,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-2003','Falafel (4 pc)',            'SIDES',     4.95,1.05,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-2004','Baba Ghanoush & Pita',      'SIDES',     5.25,1.30,TRUE, FALSE,'2020-01-01','2026-09-01 06:00:00'),
('PLU-2005','Side Greek Salad',          'SIDES',     4.75,1.20,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-2006','Extra Pita',                'SIDES',     1.75,0.30,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-3001','Baklava',                   'DESSERTS',  3.95,0.90,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-3002','Chocolate Tahini Cookie',   'DESSERTS',  2.95,0.55,TRUE, FALSE,'2021-09-01','2026-09-01 06:00:00'),
('PLU-3003','Rice Pudding',              'DESSERTS',  4.25,0.85,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-4001','Mint Lemonade',             'BEVERAGES', 3.95,0.55,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-4002','Hibiscus Iced Tea',         'BEVERAGES', 3.75,0.45,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-4003','Fountain Soda',             'BEVERAGES', 2.95,0.35,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-4004','Bottled Water',             'BEVERAGES', 2.45,0.40,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00'),
('PLU-4005','Turkish Coffee',            'BEVERAGES', 3.45,0.50,TRUE, FALSE,'2020-01-01','2026-09-01 06:00:00'),
('PLU-4006','Sparkling Water',           'BEVERAGES', 2.95,0.70,TRUE, FALSE,'2019-01-01','2026-09-01 06:00:00');

-- -----------------------------------------------------------------------------
-- 5. Data simulator (DATAGEN). Nothing here is read by dbt.
-- -----------------------------------------------------------------------------
USE SCHEMA CEDAR_SAFFRON_DB.DATAGEN;

-- Deterministic pseudo-random number in [0,1) from a key + salt.
CREATE OR REPLACE FUNCTION RND(k VARCHAR, salt VARCHAR)
  RETURNS FLOAT
  AS $$ (ABS(MOD(HASH(k, salt), 1000000)) / 1000000.0)::FLOAT $$;

CREATE OR REPLACE TABLE NUMS AS
SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1 AS n
FROM TABLE(GENERATOR(ROWCOUNT => 2000));

-- How busy each store is relative to its format baseline
CREATE OR REPLACE TABLE STORE_PROFILE (store_id VARCHAR(10), volume_factor FLOAT);
INSERT INTO STORE_PROFILE VALUES
('S001',1.25),('S002',1.00),('S003',1.05),('S004',0.95),('S005',1.15),('S006',0.90),
('S007',1.00),('S008',1.10),('S009',0.90),('S010',1.00),('S011',1.05),('S012',0.95);

-- Item popularity. MAIN = first item of an order, ADDON = sides/drinks/desserts.
-- The limited-time Hot Honey bowl only exists from its launch date.
CREATE OR REPLACE TABLE MENU_WEIGHT_INPUT (pool VARCHAR(10), item_id VARCHAR(12), weight FLOAT, valid_from DATE, valid_to DATE);
INSERT INTO MENU_WEIGHT_INPUT
SELECT 'MAIN', item_id, weight, '2000-01-01'::DATE, '2026-11-02'::DATE
FROM VALUES ('PLU-1001',30),('PLU-1002',18),('PLU-1003',14),('PLU-1004',9),('PLU-1005',12),('PLU-1006',7),
            ('PLU-1007',6),('PLU-1101',16),('PLU-1102',10),('PLU-1103',7),('PLU-1104',5),('PLU-1201',5),
            ('PLU-1202',6),('PLU-1203',4),('PLU-1301',5),('PLU-1302',4),('PLU-1401',4),('PLU-1402',3)
       AS v(item_id, weight)
UNION ALL
SELECT 'MAIN', item_id, weight, '2026-11-03'::DATE, '2099-12-31'::DATE
FROM VALUES ('PLU-1001',26),('PLU-1002',16),('PLU-1003',12),('PLU-1004',8),('PLU-1005',9),('PLU-1006',6),
            ('PLU-1007',6),('PLU-1008',22),('PLU-1101',14),('PLU-1102',9),('PLU-1103',6),('PLU-1104',5),
            ('PLU-1201',5),('PLU-1202',5),('PLU-1203',4),('PLU-1301',5),('PLU-1302',4),('PLU-1401',4),('PLU-1402',3)
       AS v(item_id, weight)
UNION ALL
SELECT 'ADDON', item_id, weight, '2000-01-01'::DATE, '2099-12-31'::DATE
FROM VALUES ('PLU-2001',20),('PLU-2002',22),('PLU-2003',9),('PLU-2004',6),('PLU-2005',5),('PLU-2006',8),
            ('PLU-3001',9),('PLU-3002',8),('PLU-3003',3),('PLU-4001',24),('PLU-4002',14),('PLU-4003',20),
            ('PLU-4004',9),('PLU-4005',4),('PLU-4006',5)
       AS v(item_id, weight);

CREATE OR REPLACE TABLE MENU_WEIGHTS AS
SELECT pool, item_id, valid_from, valid_to,
       COALESCE(SUM(weight) OVER (PARTITION BY pool, valid_from ORDER BY item_id
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0)
         / SUM(weight) OVER (PARTITION BY pool, valid_from)                      AS cum_lo,
       SUM(weight) OVER (PARTITION BY pool, valid_from ORDER BY item_id
                         ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
         / SUM(weight) OVER (PARTITION BY pool, valid_from)                      AS cum_hi
FROM MENU_WEIGHT_INPUT;

/* GENERATE_TRADING - simulates the POS, digital-ordering webhooks and loyalty
   ledger for whole business days.
     P_MODE = 'HISTORY'   backfill: rows look as if they streamed in on the day
              'LIVE'      a new trading day landing now (_loaded_at = now)
              'LATE_SYNC' an offline POS terminal syncing old in-store checks now;
                          needs P_STORE_ID and P_ORDERS_PER_STORE
   HISTORY/LIVE replace any existing rows for the dates; LATE_SYNC replaces only
   its own late checks (check numbers 9000+). Deterministic: same input, same data. */
CREATE OR REPLACE PROCEDURE GENERATE_TRADING(
    P_START            DATE,
    P_END              DATE,
    P_MODE             VARCHAR DEFAULT 'HISTORY',
    P_STORE_ID         VARCHAR DEFAULT NULL,
    P_ORDERS_PER_STORE NUMBER  DEFAULT NULL)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_seq_offset NUMBER DEFAULT 0;
    v_orders     NUMBER DEFAULT 0;
    v_lines      NUMBER DEFAULT 0;
    v_events     NUMBER DEFAULT 0;
BEGIN
    IF (P_MODE NOT IN ('HISTORY', 'LIVE', 'LATE_SYNC')) THEN
        RETURN 'P_MODE must be HISTORY, LIVE or LATE_SYNC';
    END IF;
    IF (P_MODE = 'LATE_SYNC' AND (P_STORE_ID IS NULL OR P_ORDERS_PER_STORE IS NULL)) THEN
        RETURN 'LATE_SYNC needs P_STORE_ID and P_ORDERS_PER_STORE';
    END IF;
    IF (P_MODE = 'LATE_SYNC') THEN
        v_seq_offset := 9000;
    END IF;

    -- 1. Remove rows this call will re-create (keeps the procedure idempotent)
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE AS
    SELECT order_id
    FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS
    WHERE business_date BETWEEN :P_START AND :P_END
      AND (:P_STORE_ID IS NULL OR store_id = :P_STORE_ID)
      AND ( (:P_MODE <> 'LATE_SYNC' AND SPLIT_PART(order_id, '-', 3)::NUMBER < 9000)
         OR (:P_MODE =  'LATE_SYNC' AND SPLIT_PART(order_id, '-', 3)::NUMBER >= 9000) );

    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDER_LINES   WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_PAYMENTS      WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_LOYALTY_POINTS    WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_DIGITAL_ORDER_EVENTS
        WHERE payload:order.posOrderId::STRING IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS        WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);

    -- 2. How many checks each store rings on each business date
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_STORE_DAYS AS
    WITH days AS (
        SELECT DATEADD(day, ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, :P_START) AS business_date
        FROM TABLE(GENERATOR(ROWCOUNT => 500))
    )
    SELECT d.business_date, s.store_id, s.store_format, s.timezone, s.tax_rate,
           TO_NUMBER(SUBSTR(s.store_id, 2)) AS store_num,
           CASE WHEN :P_MODE = 'LATE_SYNC' THEN :P_ORDERS_PER_STORE
           ELSE ROUND(
               CASE s.store_format WHEN 'URBAN' THEN 360 WHEN 'SUBURBAN' THEN 290 ELSE 430 END
             * p.volume_factor
             -- weekly rhythm: offices empty out at weekends, suburbs fill up
             * CASE s.store_format
                 WHEN 'URBAN' THEN DECODE(DAYOFWEEKISO(d.business_date), 1,0.95, 2,1.00, 3,1.03, 4,1.05, 5,1.08, 6,0.92, 0.82)
                 WHEN 'SUBURBAN' THEN DECODE(DAYOFWEEKISO(d.business_date), 1,0.86, 2,0.90, 3,0.95, 4,1.00, 5,1.18, 6,1.22, 1.08)
                 ELSE DECODE(DAYOFWEEKISO(d.business_date), 1,0.92, 2,0.94, 3,0.97, 4,1.00, 5,1.15, 6,1.18, 1.05)
               END
             -- US holidays: closed Thanksgiving, quiet the day before, Black Friday shoppers
             * CASE d.business_date WHEN '2026-11-26' THEN 0 WHEN '2026-11-25' THEN 0.90 WHEN '2026-11-27' THEN 1.12 ELSE 1 END
             -- new-store curve: grand-opening spike, dip, then ramp-up
             * CASE WHEN DATEDIFF(day, s.open_date, d.business_date) < 7  THEN 1.35
                    WHEN DATEDIFF(day, s.open_date, d.business_date) < 60 THEN 0.80 + 0.003 * DATEDIFF(day, s.open_date, d.business_date)
                    ELSE 1 END
             * (0.92 + 0.16 * CEDAR_SAFFRON_DB.DATAGEN.RND(s.store_id || TO_CHAR(d.business_date, 'YYYYMMDD'), 'daily'))
           ) END AS order_count
    FROM days d
    JOIN CEDAR_SAFFRON_DB.RAW.RAW_STORES s           ON d.business_date >= s.open_date
    JOIN CEDAR_SAFFRON_DB.DATAGEN.STORE_PROFILE p    ON p.store_id = s.store_id
    WHERE d.business_date <= :P_END
      AND (:P_STORE_ID IS NULL OR s.store_id = :P_STORE_ID);

    -- 3. Checks: channel, time of day, basket size, status, loyalty identity
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_ORDERS AS
    WITH base AS (
        SELECT sd.*,
               sd.store_id || '-' || TO_CHAR(sd.business_date, 'YYYYMMDD') || '-' || LPAD(TO_VARCHAR(n.n + :v_seq_offset), 4, '0') AS order_id
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_STORE_DAYS sd
        JOIN CEDAR_SAFFRON_DB.DATAGEN.NUMS n ON n.n < sd.order_count
    ),
    r AS (
        SELECT b.*,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'channel') AS u_ch,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'fulfil')  AS u_ff,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'daypart') AS u_dp,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 't1')      AS u_t1,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 't2')      AS u_t2,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'lines')   AS u_ln,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'status')  AS u_st,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'loyal')   AS u_ly,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'member')  AS u_mb,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'guests')  AS u_gc,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'term')    AS u_tm,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id, 'close')   AS u_cl
        FROM base b
    ),
    c AS (
        SELECT r.*,
               CASE
                 WHEN :P_MODE = 'LATE_SYNC' THEN IFF(u_ch < 0.65, 'COUNTER', 'KIOSK')   -- only in-store terminals work offline
                 WHEN store_format = 'URBAN' THEN
                   CASE WHEN u_ch < 0.28 THEN 'COUNTER' WHEN u_ch < 0.43 THEN 'KIOSK' WHEN u_ch < 0.62 THEN 'APP'
                        WHEN u_ch < 0.69 THEN 'WEB' WHEN u_ch < 0.87 THEN 'DOORDASH' WHEN u_ch < 0.96 THEN 'UBER_EATS' ELSE 'GRUBHUB' END
                 WHEN store_format = 'SUBURBAN' THEN
                   CASE WHEN u_ch < 0.32 THEN 'COUNTER' WHEN u_ch < 0.50 THEN 'KIOSK' WHEN u_ch < 0.70 THEN 'APP'
                        WHEN u_ch < 0.78 THEN 'WEB' WHEN u_ch < 0.91 THEN 'DOORDASH' WHEN u_ch < 0.97 THEN 'UBER_EATS' ELSE 'GRUBHUB' END
                 ELSE
                   CASE WHEN u_ch < 0.15 THEN 'COUNTER' WHEN u_ch < 0.25 THEN 'KIOSK' WHEN u_ch < 0.68 THEN 'DRIVE_THRU'
                        WHEN u_ch < 0.80 THEN 'APP' WHEN u_ch < 0.85 THEN 'WEB' WHEN u_ch < 0.94 THEN 'DOORDASH'
                        WHEN u_ch < 0.98 THEN 'UBER_EATS' ELSE 'GRUBHUB' END
               END AS order_source,
               -- minutes after midnight of the business date (lunch and dinner peaks,
               -- drive-thru stores trade until 1 a.m., still the same business date)
               CASE WHEN store_format = 'DRIVE_THRU' THEN
                      CASE WHEN u_dp < 0.44 THEN 630  + 210 * (u_t1 + u_t2) / 2
                           WHEN u_dp < 0.57 THEN 840  + 180 * (u_t1 + u_t2) / 2
                           WHEN u_dp < 0.86 THEN 1020 + 210 * (u_t1 + u_t2) / 2
                           WHEN u_dp < 0.92 THEN 1230 + 90  * u_t1
                           ELSE 1320 + 180 * u_t1 END
                    ELSE
                      CASE WHEN u_dp < 0.50 THEN 630  + 210 * (u_t1 + u_t2) / 2
                           WHEN u_dp < 0.63 THEN 840  + 180 * (u_t1 + u_t2) / 2
                           WHEN u_dp < 0.94 THEN 1020 + 210 * (u_t1 + u_t2) / 2
                           ELSE 1230 + 89 * u_t1 END
               END AS open_minute
        FROM r
    ),
    d AS (
        SELECT c.*,
               order_source IN ('DOORDASH', 'UBER_EATS', 'GRUBHUB')               AS is_marketplace,
               order_source IN ('APP', 'WEB', 'DOORDASH', 'UBER_EATS', 'GRUBHUB') AS is_digital,
               (open_minute BETWEEN 690 AND 810) OR (open_minute BETWEEN 1065 AND 1170) AS is_peak,
               DATEADD(second, ROUND(open_minute * 60)::INT, business_date::TIMESTAMP_NTZ) AS opened_at_local
        FROM c
    )
    SELECT d.order_id, d.store_id, d.store_num, d.business_date, d.store_format, d.timezone, d.tax_rate,
           d.order_source, d.is_marketplace, d.is_digital, d.is_peak,
           CASE WHEN d.order_source IN ('COUNTER', 'KIOSK') THEN IFF(d.u_ff < 0.55, 'DINE_IN', 'TAKEOUT')
                WHEN d.order_source = 'DRIVE_THRU'          THEN 'DRIVE_THRU'
                WHEN d.order_source IN ('APP', 'WEB')        THEN IFF(d.u_ff < 0.80, 'PICKUP', 'DELIVERY')
                ELSE IFF(d.u_ff < 0.92, 'DELIVERY', 'PICKUP') END AS fulfillment_type,
           CASE WHEN d.order_source = 'COUNTER'    THEN 'POS-0' || TO_VARCHAR((1 + FLOOR(d.u_tm * 3))::INT)
                WHEN d.order_source = 'KIOSK'      THEN 'KIOSK-0' || TO_VARCHAR((1 + FLOOR(d.u_tm * 2))::INT)
                WHEN d.order_source = 'DRIVE_THRU' THEN 'DT-0' || TO_VARCHAR((1 + FLOOR(d.u_tm * 2))::INT)
                WHEN d.is_marketplace              THEN 'MARKETPLACE-INTEGRATION'
                ELSE 'ONLINE-ORDERING' END AS terminal_id,
           d.opened_at_local,
           CONVERT_TIMEZONE(d.timezone, 'UTC', d.opened_at_local) AS opened_at_utc,
           DATEADD(second,
                   ROUND(CASE WHEN d.is_digital THEN 30 + 60 * d.u_cl
                              WHEN d.order_source = 'DRIVE_THRU' THEN 120 + 240 * d.u_cl
                              ELSE 60 + 180 * d.u_cl END)::INT,
                   CONVERT_TIMEZONE(d.timezone, 'UTC', d.opened_at_local)) AS closed_at_utc,
           CASE WHEN d.order_source IN ('COUNTER', 'KIOSK') AND d.u_ff < 0.55
                THEN CASE WHEN d.u_gc < 0.45 THEN 1 WHEN d.u_gc < 0.80 THEN 2 WHEN d.u_gc < 0.93 THEN 3 ELSE 4 END
                ELSE 1 END AS guest_count,
           CASE WHEN d.is_marketplace THEN
                  CASE WHEN d.u_ln < 0.18 THEN 1 WHEN d.u_ln < 0.48 THEN 2 WHEN d.u_ln < 0.74 THEN 3
                       WHEN d.u_ln < 0.89 THEN 4 WHEN d.u_ln < 0.97 THEN 5 ELSE 6 END
                WHEN d.is_digital THEN
                  CASE WHEN d.u_ln < 0.28 THEN 1 WHEN d.u_ln < 0.62 THEN 2 WHEN d.u_ln < 0.84 THEN 3
                       WHEN d.u_ln < 0.94 THEN 4 ELSE 5 END
                ELSE
                  CASE WHEN d.u_ln < 0.34 THEN 1 WHEN d.u_ln < 0.70 THEN 2 WHEN d.u_ln < 0.88 THEN 3
                       WHEN d.u_ln < 0.96 THEN 4 ELSE 5 END
           END AS line_count,
           CASE WHEN d.u_st < 0.011 THEN 'VOIDED' WHEN d.u_st < 0.019 THEN 'REFUNDED' ELSE 'COMPLETED' END AS order_status,
           IFF(d.u_ly < CASE d.order_source WHEN 'APP' THEN 0.85 WHEN 'WEB' THEN 0.55 WHEN 'KIOSK' THEN 0.30
                                            WHEN 'COUNTER' THEN 0.18 WHEN 'DRIVE_THRU' THEN 0.12 ELSE 0 END,
               'M' || LPAD(TO_VARCHAR((FLOOR(2500 * POW(d.u_mb, 2.2)) * 12 + d.store_num)::INT), 6, '0'),
               NULL) AS candidate_member_id
    FROM d;

    -- 4. Order lines: items, quantities, modifiers, price actually charged
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_LINES AS
    WITH l AS (
        SELECT o.order_id, o.business_date, o.is_marketplace,
               n.n + 1 AS line_number,
               o.order_id || '-' || LPAD(TO_VARCHAR(n.n + 1), 2, '0') AS order_line_id,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'pool') AS u_pool,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'item') AS u_item,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'qty')  AS u_q,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'm1')   AS u_m1,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'm2')   AS u_m2,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'm3')   AS u_m3,
               CEDAR_SAFFRON_DB.DATAGEN.RND(o.order_id || '-' || n.n, 'm4')   AS u_m4
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_ORDERS o
        JOIN CEDAR_SAFFRON_DB.DATAGEN.NUMS n ON n.n < o.line_count
    ),
    picked AS (
        SELECT l.*, w.item_id, mi.category, mi.list_price,
               mi.category IN ('BOWLS', 'PITAS', 'PLATES', 'SALADS') AS is_entree
        FROM l
        JOIN CEDAR_SAFFRON_DB.DATAGEN.MENU_WEIGHTS w
          ON w.pool = IFF(l.line_number = 1 OR l.u_pool < 0.18, 'MAIN', 'ADDON')
         AND l.business_date BETWEEN w.valid_from AND w.valid_to
         AND l.u_item >= w.cum_lo AND l.u_item < w.cum_hi
        JOIN CEDAR_SAFFRON_DB.RAW.RAW_MENU_ITEMS mi ON mi.item_id = w.item_id
    ),
    priced AS (
        SELECT p.*,
               -- in-store price on the day (entrees were $0.50 cheaper before 15 Oct)
               IFF(p.is_entree AND p.business_date < '2026-10-15', p.list_price - 0.50, p.list_price) AS store_price,
               IFF(p.category IN ('BEVERAGES', 'SIDES', 'DESSERTS'),
                   CASE WHEN p.u_q < 0.86 THEN 1 WHEN p.u_q < 0.97 THEN 2 ELSE 3 END,
                   IFF(p.u_q < 0.95, 1, 2)) AS quantity,
               IFF(p.is_entree AND p.u_m1 < 0.24,
                   CASE WHEN p.u_m2 < 0.40 THEN OBJECT_CONSTRUCT('modifier', 'Extra Chicken', 'price', 3.00)
                        WHEN p.u_m2 < 0.65 THEN OBJECT_CONSTRUCT('modifier', 'Add Feta',      'price', 1.25)
                        WHEN p.u_m2 < 0.85 THEN OBJECT_CONSTRUCT('modifier', 'Add Avocado',   'price', 2.00)
                        ELSE                    OBJECT_CONSTRUCT('modifier', 'Extra Falafel', 'price', 2.50) END,
                   NULL) AS paid_mod,
               IFF(p.is_entree AND p.u_m3 < 0.30,
                   OBJECT_CONSTRUCT('modifier', CASE WHEN p.u_m4 < 0.35 THEN 'No Onion' WHEN p.u_m4 < 0.65 THEN 'Sauce on Side'
                                                     WHEN p.u_m4 < 0.85 THEN 'Extra Spicy' ELSE 'Light Rice' END,
                                    'price', 0),
                   NULL) AS free_mod
        FROM picked p
    )
    SELECT order_line_id, order_id, line_number, item_id, quantity,
           -- delivery marketplaces carry a ~15% menu mark-up, rounded to a .x9 price
           IFF(is_marketplace, CEIL(store_price * 1.15 * 10) / 10 - 0.01, store_price)::NUMBER(10,2) AS unit_price,
           ARRAY_CONSTRUCT_COMPACT(paid_mod, free_mod) AS modifiers,
           COALESCE(paid_mod:price::NUMBER(10,2), 0) AS modifier_amount,
           (quantity * (IFF(is_marketplace, CEIL(store_price * 1.15 * 10) / 10 - 0.01, store_price)
                        + COALESCE(paid_mod:price::NUMBER(10,2), 0)))::NUMBER(12,2) AS line_gross_amount
    FROM priced;

    -- 5. Check-level money: discounts, tax, tips, tenders, loyalty, digital timings
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN AS
    WITH sub AS (
        SELECT order_id, SUM(line_gross_amount) AS subtotal_amount
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_LINES GROUP BY order_id
    ),
    o AS (
        SELECT t.*, s.subtotal_amount,
               m.member_id AS loyalty_member_id,                 -- only if enrolled before the visit
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'disc')   AS u_ds,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'tip')    AS u_tp,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'tipr')   AS u_tr,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'tender') AS u_td,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'brand')  AS u_br,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'split')  AS u_sp,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'prep1')  AS u_p1,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'prep2')  AS u_p2,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'hand1')  AS u_h1,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'hand2')  AS u_h2,
               CEDAR_SAFFRON_DB.DATAGEN.RND(t.order_id, 'late')   AS u_lt
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_ORDERS t
        JOIN sub s ON s.order_id = t.order_id
        LEFT JOIN CEDAR_SAFFRON_DB.RAW.RAW_LOYALTY_MEMBERS m
               ON m.member_id = t.candidate_member_id
              AND m.enrolled_at_utc <= t.opened_at_utc
    ),
    disc AS (
        SELECT o.*,
               CASE WHEN loyalty_member_id IS NOT NULL AND u_ds < 0.07                     THEN 'LOYALTY_REWARD'
                    WHEN order_source IN ('APP', 'WEB') AND u_ds < 0.17                    THEN 'APP_PROMO'
                    WHEN is_marketplace AND u_ds < 0.12                                    THEN 'MARKETPLACE_PROMO'
                    WHEN order_source IN ('COUNTER', 'KIOSK', 'DRIVE_THRU') AND u_ds < 0.010 THEN 'EMPLOYEE_MEAL'
                    WHEN order_source IN ('COUNTER', 'DRIVE_THRU') AND u_ds < 0.016          THEN 'MANAGER_COMP'
               END AS discount_type,
               CASE WHEN is_marketplace THEN 'MARKETPLACE'
                    WHEN order_source = 'APP' THEN
                      CASE WHEN u_td < 0.35 THEN 'APP_STORED_VALUE' WHEN u_td < 0.62 THEN 'APPLE_PAY'
                           WHEN u_td < 0.70 THEN 'GOOGLE_PAY' ELSE 'CREDIT_CARD' END
                    WHEN order_source = 'WEB' THEN IFF(u_td < 0.85, 'CREDIT_CARD', 'DEBIT_CARD')
                    ELSE
                      CASE WHEN u_td < 0.09 THEN 'CASH' WHEN u_td < 0.12 THEN 'GIFT_CARD' WHEN u_td < 0.62 THEN 'CREDIT_CARD'
                           WHEN u_td < 0.82 THEN 'DEBIT_CARD' WHEN u_td < 0.95 THEN 'APPLE_PAY' ELSE 'GOOGLE_PAY' END
               END AS tender_type,
               CASE WHEN is_marketplace THEN 0                                        -- courier tips stay on the marketplace
                    WHEN fulfillment_type = 'DELIVERY' AND u_tp < 0.85 THEN 0.15 + 0.05 * u_tr
                    WHEN fulfillment_type = 'PICKUP'   AND u_tp < 0.30 THEN 0.10 + 0.05 * u_tr
                    WHEN order_source IN ('COUNTER', 'KIOSK') AND u_tp < 0.28 THEN 0.10 + 0.08 * u_tr
                    WHEN order_source = 'DRIVE_THRU' AND u_tp < 0.05 THEN 0.10
                    ELSE 0 END AS tip_rate
        FROM o
    ),
    amt AS (
        SELECT disc.*,
               CASE discount_type
                 WHEN 'LOYALTY_REWARD'    THEN LEAST(subtotal_amount, 10.00)
                 WHEN 'APP_PROMO'         THEN ROUND(subtotal_amount * 0.15, 2)
                 WHEN 'MARKETPLACE_PROMO' THEN LEAST(ROUND(subtotal_amount * 0.20, 2), 8.00)
                 WHEN 'EMPLOYEE_MEAL'     THEN ROUND(subtotal_amount * 0.50, 2)
                 WHEN 'MANAGER_COMP'      THEN subtotal_amount
                 ELSE 0 END AS discount_amount
        FROM disc
    )
    SELECT amt.*,
           ROUND((subtotal_amount - discount_amount) * tax_rate, 2) AS tax_amount,
           IFF(order_status = 'VOIDED' OR tender_type = 'CASH', 0,
               ROUND((subtotal_amount - discount_amount) * tip_rate, 2)) AS tip_amount,
           subtotal_amount - discount_amount
             + ROUND((subtotal_amount - discount_amount) * tax_rate, 2)
             + IFF(order_status = 'VOIDED' OR tender_type = 'CASH', 0, ROUND((subtotal_amount - discount_amount) * tip_rate, 2)) AS total_amount,
           CASE WHEN tender_type IN ('CREDIT_CARD', 'DEBIT_CARD', 'APPLE_PAY', 'GOOGLE_PAY') THEN
                  CASE WHEN u_br < 0.52 THEN 'VISA' WHEN u_br < 0.80 THEN 'MASTERCARD' WHEN u_br < 0.94 THEN 'AMEX' ELSE 'DISCOVER' END
           END AS card_brand,
           -- when the row reached Snowflake: streamed minutes after close, a few
           -- offline terminals sync a day or two later, LIVE/LATE_SYNC = now
           CASE WHEN :P_MODE <> 'HISTORY' THEN SYSDATE()
                WHEN NOT is_digital AND u_lt < 0.004 THEN DATEADD(minute, ROUND(1440 + 1440 * u_lt * 250)::INT, closed_at_utc)
                ELSE DATEADD(second, ROUND(90 + 480 * u_lt)::INT, closed_at_utc) END AS loaded_at,
           -- digital ordering: kitchen promise vs reality (tight at lunch and dinner peaks)
           IFF(is_digital, IFF(is_peak, 16, 15), NULL) AS quoted_prep_minutes,
           IFF(is_digital, ROUND((4.5 + 1.2 * line_count + IFF(is_peak, 6, 2) * u_p1 + 12 * POW(u_p2, 5)) * 60)::INT, NULL) AS actual_prep_seconds,
           DECODE(order_source, 'DOORDASH', 0.25, 'UBER_EATS', 0.27, 'GRUBHUB', 0.20) AS commission_rate
    FROM amt;

    -- 6. Land everything in RAW
    INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS
    SELECT order_id, store_id, business_date, terminal_id, order_source, fulfillment_type,
           opened_at_utc, closed_at_utc, guest_count, order_status, loyalty_member_id, discount_type,
           subtotal_amount, discount_amount, tax_amount, tip_amount, total_amount,
           IFF(order_status = 'REFUNDED', total_amount, 0), loaded_at
    FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN;
    v_orders := SQLROWCOUNT;

    INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDER_LINES
    SELECT l.order_line_id, l.order_id, l.line_number, l.item_id, l.quantity, l.unit_price,
           l.modifiers, l.modifier_amount, l.line_gross_amount, f.loaded_at
    FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_LINES l
    JOIN CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN f ON f.order_id = l.order_id;
    v_lines := SQLROWCOUNT;

    INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_POS_PAYMENTS
    WITH p AS (
        SELECT f.*,
               (u_sp < 0.025 AND tender_type IN ('CREDIT_CARD', 'DEBIT_CARD') AND total_amount > 15) AS is_split,
               ROUND(LEAST(25, total_amount * 0.5), 2) AS gift_portion
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN f
        WHERE order_status <> 'VOIDED' AND total_amount > 0
    )
    SELECT order_id || '-P1', order_id, tender_type, card_brand,
           IFF(is_split, total_amount - gift_portion, total_amount), tip_amount, closed_at_utc, loaded_at
    FROM p
    UNION ALL
    SELECT order_id || '-P2', order_id, 'GIFT_CARD', NULL, gift_portion, 0, closed_at_utc, loaded_at
    FROM p WHERE is_split;

    INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_LOYALTY_POINTS
    SELECT order_id || '-EARN', loyalty_member_id, order_id, 'EARN',
           FLOOR(subtotal_amount - discount_amount) * 10, closed_at_utc, loaded_at
    FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN
    WHERE loyalty_member_id IS NOT NULL AND order_status = 'COMPLETED' AND subtotal_amount - discount_amount >= 1
    UNION ALL
    SELECT order_id || '-REDEEM', loyalty_member_id, order_id, 'REDEEM', -1000, closed_at_utc, loaded_at
    FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN
    WHERE discount_type = 'LOYALTY_REWARD' AND order_status <> 'VOIDED';

    -- Webhook events: placed -> accepted -> ready -> picked up -> delivered (or cancelled).
    -- Webhooks are "at-least-once": ~1% of events arrive twice.
    INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_DIGITAL_ORDER_EVENTS (event_id, received_at, payload)
    WITH dig AS (
        SELECT f.*,
               DATEADD(second, actual_prep_seconds, opened_at_utc) AS ready_at,
               CASE WHEN fulfillment_type = 'PICKUP'
                    THEN DATEADD(second, ROUND(60 + 900 * u_h2)::INT, DATEADD(second, actual_prep_seconds, opened_at_utc))
                    ELSE DATEADD(second, 30, GREATEST(DATEADD(second, actual_prep_seconds, opened_at_utc),
                                                      DATEADD(second, ROUND(quoted_prep_minutes * 60 - 180 + 720 * u_h2)::INT, opened_at_utc)))
               END AS picked_up_at,
               CASE order_source WHEN 'DOORDASH' THEN 'DD-' WHEN 'UBER_EATS' THEN 'UE-' WHEN 'GRUBHUB' THEN 'GH-' ELSE 'CSK-' END
                 || UPPER(SUBSTR(SHA2(order_id, 256), 1, 10)) AS external_order_id
        FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_FIN f
        WHERE is_digital
    ),
    ev AS (
        SELECT dig.*, 'ORDER_PLACED' AS event_type, opened_at_utc AS event_ts FROM dig
        UNION ALL
        SELECT dig.*, 'ORDER_ACCEPTED', DATEADD(second, ROUND(IFF(is_marketplace, 20 + 100 * u_h1, 5))::INT, opened_at_utc) FROM dig
        UNION ALL
        SELECT dig.*, 'ORDER_CANCELLED', DATEADD(second, ROUND(120 + 300 * u_h1)::INT, opened_at_utc) FROM dig WHERE order_status = 'VOIDED'
        UNION ALL
        SELECT dig.*, 'ORDER_READY', ready_at FROM dig WHERE order_status <> 'VOIDED'
        UNION ALL
        SELECT dig.*, 'ORDER_PICKED_UP', picked_up_at FROM dig WHERE order_status <> 'VOIDED'
        UNION ALL
        SELECT dig.*, 'ORDER_DELIVERED', DATEADD(second, ROUND(480 + 1200 * u_h1)::INT, picked_up_at) FROM dig
        WHERE order_status <> 'VOIDED' AND fulfillment_type = 'DELIVERY'
    ),
    payloads AS (
        SELECT order_id || '-' || event_type AS event_id,
               IFF(:P_MODE = 'HISTORY', DATEADD(second, ROUND(1 + 19 * u_h2)::INT, event_ts), SYSDATE()) AS received_at,
               OBJECT_CONSTRUCT(
                   'eventId',    order_id || '-' || event_type,
                   'eventType',  event_type,
                   'occurredAt', TO_VARCHAR(event_ts, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                   'source',     IFF(is_marketplace, 'MARKETPLACE_WEBHOOK', 'ORDERING_PLATFORM'),
                   'order',      OBJECT_CONSTRUCT('posOrderId', order_id, 'externalOrderId', external_order_id,
                                                  'platform', order_source, 'fulfillment', fulfillment_type),
                   'store',      OBJECT_CONSTRUCT('storeId', store_id),
                   'quote',      IFF(event_type IN ('ORDER_PLACED', 'ORDER_ACCEPTED'),
                                     OBJECT_CONSTRUCT('prepMinutes', quoted_prep_minutes), NULL),
                   'financials', IFF(event_type = 'ORDER_PLACED',
                                     OBJECT_CONSTRUCT('subtotal', subtotal_amount - discount_amount,
                                                      'commissionRate', commission_rate,
                                                      'commissionAmount', ROUND((subtotal_amount - discount_amount) * commission_rate, 2)),
                                     NULL)
               ) AS payload,
               CEDAR_SAFFRON_DB.DATAGEN.RND(order_id || event_type, 'dup') AS u_dup
        FROM ev
    )
    SELECT event_id, received_at, payload FROM payloads
    UNION ALL
    SELECT event_id, DATEADD(second, 30, received_at), payload FROM payloads WHERE u_dup < 0.01;
    v_events := SQLROWCOUNT;

    RETURN P_MODE || ' ' || TO_VARCHAR(P_START) || '..' || TO_VARCHAR(P_END) || ': '
        || v_orders || ' orders, ' || v_lines || ' lines, ' || v_events || ' digital events';
END;
$$;

/* RESET_TO_BASELINE - removes everything the live demo adds (business dates
   after 2026-12-09, late-synced checks 9000+, lines for unknown PLUs) so the
   next rehearsal starts from the same history. */
CREATE OR REPLACE PROCEDURE RESET_TO_BASELINE()
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
BEGIN
    CREATE OR REPLACE TEMPORARY TABLE CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE AS
    SELECT order_id
    FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS
    WHERE business_date > '2026-12-09'
       OR SPLIT_PART(order_id, '-', 3)::NUMBER >= 9000;

    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDER_LINES
        WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE)
           OR item_id NOT IN (SELECT item_id FROM CEDAR_SAFFRON_DB.RAW.RAW_MENU_ITEMS);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_PAYMENTS   WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_LOYALTY_POINTS WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_DIGITAL_ORDER_EVENTS
        WHERE payload:order.posOrderId::STRING IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    DELETE FROM CEDAR_SAFFRON_DB.RAW.RAW_POS_ORDERS     WHERE order_id IN (SELECT order_id FROM CEDAR_SAFFRON_DB.DATAGEN.TMP_REPLACE);
    RETURN 'RAW reset to the 2026-09-12 .. 2026-12-09 baseline';
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. Generate: loyalty members, then 89 days of trading history
-- -----------------------------------------------------------------------------
-- 30,000 members, 2,500 per home store. Lower-numbered members per store are the
-- regulars (they visit far more often). The new Seattle store members all
-- joined after it opened.
INSERT INTO CEDAR_SAFFRON_DB.RAW.RAW_LOYALTY_MEMBERS
WITH m AS (
    SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS member_num
    FROM TABLE(GENERATOR(ROWCOUNT => 30000))
),
a AS (
    SELECT member_num,
           'M' || LPAD(TO_VARCHAR(member_num), 6, '0')          AS member_id,
           'S' || LPAD(TO_VARCHAR(MOD(member_num - 1, 12) + 1), 3, '0') AS home_store_id,
           FLOOR((member_num - 1) / 12)                          AS k,
           CEDAR_SAFFRON_DB.DATAGEN.RND(TO_VARCHAR(member_num), 'cohort') AS u_c,
           CEDAR_SAFFRON_DB.DATAGEN.RND(TO_VARCHAR(member_num), 'enrol')  AS u_e
    FROM m
)
SELECT member_id,
       CASE WHEN home_store_id = 'S012' THEN DATEADD(minute, FLOOR(u_e * 34 * 1440)::INT, '2026-11-05 16:00:00'::TIMESTAMP_NTZ)
            WHEN u_c < 0.85 OR k < 300  THEN DATEADD(minute, FLOOR(u_e * 1380 * 1440)::INT, '2022-12-01 12:00:00'::TIMESTAMP_NTZ)
            ELSE                             DATEADD(minute, FLOOR(u_e * 88 * 1440)::INT, '2026-09-12 12:00:00'::TIMESTAMP_NTZ)
       END AS enrolled_at_utc,
       home_store_id,
       CASE WHEN k < 120 THEN 'PLATINUM' WHEN k < 600 THEN 'GOLD' ELSE 'MEMBER' END AS tier,
       SHA2('guest' || member_num || '@example.com', 256) AS email_sha256,
       IFF(CEDAR_SAFFRON_DB.DATAGEN.RND(member_id, 'bday') < 0.2, NULL,
           (1 + FLOOR(12 * CEDAR_SAFFRON_DB.DATAGEN.RND(member_id, 'bmonth')))::INT) AS birth_month,
       CEDAR_SAFFRON_DB.DATAGEN.RND(member_id, 'optin') < 0.62 AS marketing_opt_in,
       '2026-09-12 05:00:00'::TIMESTAMP_NTZ AS _loaded_at
FROM a;

ALTER WAREHOUSE CEDAR_TRANSFORM_WH SET WAREHOUSE_SIZE = 'MEDIUM';   -- one-off bulk load
CALL CEDAR_SAFFRON_DB.DATAGEN.GENERATE_TRADING('2026-09-12'::DATE, '2026-12-09'::DATE, 'HISTORY');
ALTER WAREHOUSE CEDAR_TRANSFORM_WH SET WAREHOUSE_SIZE = 'XSMALL';

-- -----------------------------------------------------------------------------
-- 7. Observability for DBT PROJECT executions (ACCOUNTADMIN holds the
--    MODIFY LOG/TRACE/METRIC LEVEL account privileges)
-- -----------------------------------------------------------------------------
USE ROLE ACCOUNTADMIN;
ALTER SCHEMA CEDAR_SAFFRON_DB.DBT_OPS SET LOG_LEVEL    = 'INFO';
ALTER SCHEMA CEDAR_SAFFRON_DB.DBT_OPS SET TRACE_LEVEL  = 'ALWAYS';
ALTER SCHEMA CEDAR_SAFFRON_DB.DBT_OPS SET METRIC_LEVEL = 'ALL';

-- -----------------------------------------------------------------------------
-- 8. Sanity checks
-- -----------------------------------------------------------------------------
USE ROLE CEDAR_DBT_ROLE;
USE SCHEMA CEDAR_SAFFRON_DB.RAW;

SELECT 'stores' AS tbl, COUNT(*) AS row_count FROM RAW_STORES
UNION ALL SELECT 'menu_items',     COUNT(*) FROM RAW_MENU_ITEMS
UNION ALL SELECT 'pos_orders',     COUNT(*) FROM RAW_POS_ORDERS
UNION ALL SELECT 'pos_order_lines',COUNT(*) FROM RAW_POS_ORDER_LINES
UNION ALL SELECT 'pos_payments',   COUNT(*) FROM RAW_POS_PAYMENTS
UNION ALL SELECT 'digital_events', COUNT(*) FROM RAW_DIGITAL_ORDER_EVENTS
UNION ALL SELECT 'loyalty_members',COUNT(*) FROM RAW_LOYALTY_MEMBERS
UNION ALL SELECT 'loyalty_points', COUNT(*) FROM RAW_LOYALTY_POINTS;

-- Does it look like a restaurant? Channel mix and average check by store format
SELECT s.store_format, o.order_source,
       COUNT(*)                                        AS checks,
       ROUND(AVG(o.subtotal_amount - o.discount_amount), 2) AS avg_net_check,
       ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (PARTITION BY s.store_format), 1) AS pct_of_format
FROM RAW_POS_ORDERS o JOIN RAW_STORES s USING (store_id)
WHERE o.order_status = 'COMPLETED'
GROUP BY 1, 2
ORDER BY 1, 3 DESC;

SELECT SYSTEM$SUPPORTED_DBT_VERSIONS();   -- pick the dbt version you will pin (>= 1.10.15)
