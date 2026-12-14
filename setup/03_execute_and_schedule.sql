/* =============================================================================
   03_execute_and_schedule.sql  -  run, schedule and observe the DBT PROJECT object
   -----------------------------------------------------------------------------
   Prerequisite: the project is deployed as CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
   (Workspace: Connect > Deploy dbt project, or `snow dbt deploy`) by a session
   whose active role was CEDAR_DBT_ROLE, so that role owns the object.
   Always pass --target explicitly: the profile's default target is dev.
   ============================================================================= */

USE ROLE CEDAR_DBT_ROLE;
USE WAREHOUSE CEDAR_TRANSFORM_WH;
USE SCHEMA CEDAR_SAFFRON_DB.DBT_OPS;

-- -----------------------------------------------------------------------------
-- 1. The project is a first-class, versioned schema object
-- -----------------------------------------------------------------------------
SHOW DBT PROJECTS IN SCHEMA CEDAR_SAFFRON_DB.DBT_OPS;   -- dbt_version, default_target, last_deployed_from
DESCRIBE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT;
-- Deployed files live at default_version_location_uri (SHOW output above).
-- A deploy (Workspace or snow dbt deploy) replaces versions/live/; Git holds history.
SHOW VERSIONS IN DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT;
LIST 'snow://dbt/CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT/versions/live/';

-- -----------------------------------------------------------------------------
-- 2. Run it: dbt build = models + tests in DAG order (a failing test skips
--    everything downstream of it). First prod run loads all history.
-- -----------------------------------------------------------------------------
EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
  ARGS = 'build --target prod';

SHOW VIEWS  IN SCHEMA CEDAR_SAFFRON_DB.STAGING;
SHOW VIEWS  IN SCHEMA CEDAR_SAFFRON_DB.INTERMEDIATE;
SHOW TABLES IN SCHEMA CEDAR_SAFFRON_DB.MARTS;

-- What the client cares about: sales by channel, and what each channel really earns
SELECT channel_group,
       SUM(transactions)                                       AS transactions,
       SUM(net_sales)                                          AS net_sales,
       ROUND(SUM(net_sales) / NULLIF(SUM(transactions), 0), 2) AS average_check,
       SUM(marketplace_commission)                             AS marketplace_commission,
       SUM(net_sales_after_commission)                         AS net_after_commission
FROM CEDAR_SAFFRON_DB.MARTS.AGG_STORE_DAILY
GROUP BY channel_group
ORDER BY net_sales DESC;

-- Analysts see marts through their own role (grants applied by dbt)
USE ROLE CEDAR_ANALYST_ROLE;
SELECT rfm_segment, COUNT(*) AS guests, ROUND(AVG(lifetime_net_sales), 2) AS avg_value
FROM CEDAR_SAFFRON_DB.MARTS.GUEST_360
GROUP BY rfm_segment ORDER BY guests DESC;
USE ROLE CEDAR_DBT_ROLE;

-- -----------------------------------------------------------------------------
-- 3. Schedule it with a native Task (user-managed warehouse: serverless tasks
--    cannot execute dbt project objects). Same warehouse as the prod profile.
-- -----------------------------------------------------------------------------
CREATE OR ALTER TASK CEDAR_SAFFRON_DB.DBT_OPS.RUN_CEDAR_DBT_HOURLY
  WAREHOUSE = CEDAR_TRANSFORM_WH
  SCHEDULE  = '60 MINUTES'
  COMMENT   = 'Hourly dbt build of Cedar & Saffron analytics (prod target)'
AS
  EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
    ARGS = 'build --target prod';

ALTER TASK CEDAR_SAFFRON_DB.DBT_OPS.RUN_CEDAR_DBT_HOURLY RESUME;
EXECUTE TASK CEDAR_SAFFRON_DB.DBT_OPS.RUN_CEDAR_DBT_HOURLY;      -- fire once now

SELECT name, state, scheduled_time, completed_time, error_message
FROM TABLE(CEDAR_SAFFRON_DB.INFORMATION_SCHEMA.TASK_HISTORY(
       TASK_NAME => 'RUN_CEDAR_DBT_HOURLY', RESULT_LIMIT => 10))
ORDER BY scheduled_time DESC;

-- Trial credits: suspend when you are not rehearsing.
-- ALTER TASK CEDAR_SAFFRON_DB.DBT_OPS.RUN_CEDAR_DBT_HOURLY SUSPEND;

-- -----------------------------------------------------------------------------
-- 4. Observability: run history, artifacts, cost attribution
--    UI: Transformation > dbt Projects > CEDAR_SAFFRON_DBT > Run History > a run
--        > Query Details > DAG tab > "Show columns" for column-level lineage
-- -----------------------------------------------------------------------------
SELECT *
FROM TABLE(SNOWFLAKE.INFORMATION_SCHEMA.DBT_PROJECT_EXECUTION_HISTORY(
       DATABASE    => 'CEDAR_SAFFRON_DB',
       SCHEMA      => 'DBT_OPS',
       OBJECT_NAME => 'CEDAR_SAFFRON_DBT'))
ORDER BY query_end_time DESC
LIMIT 10;

SET last_run_qid = (
  SELECT query_id
  FROM TABLE(SNOWFLAKE.INFORMATION_SCHEMA.DBT_PROJECT_EXECUTION_HISTORY(
         DATABASE    => 'CEDAR_SAFFRON_DB',
         SCHEMA      => 'DBT_OPS',
         OBJECT_NAME => 'CEDAR_SAFFRON_DBT'))
  ORDER BY query_end_time DESC
  LIMIT 1);

SELECT SYSTEM$LOCATE_DBT_ARTIFACTS($last_run_qid);   -- snow://dbt/.../results/query_id_<id>/
-- LIST '<path returned above>';                     -- manifest.json, run_results.json, dbt.log

-- Every model query carries the query tag set in dbt_project.yml: use it to find
-- the pipeline's queries and their run times
SELECT query_tag, COUNT(*) AS queries, ROUND(SUM(total_elapsed_time) / 1000, 1) AS elapsed_seconds
FROM TABLE(CEDAR_SAFFRON_DB.INFORMATION_SCHEMA.QUERY_HISTORY(RESULT_LIMIT => 10000))
WHERE query_tag = 'cedar_saffron_dbt'
GROUP BY query_tag;

-- What the pipeline costs: CEDAR_TRANSFORM_WH serves only this pipeline, so its
-- metered credits are the pipeline's cost (account usage: admin or FinOps role;
-- the view can lag by a few hours)
SELECT DATE(start_time) AS day, ROUND(SUM(credits_used), 4) AS credits
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY
WHERE warehouse_name = 'CEDAR_TRANSFORM_WH'
  AND start_time >= DATEADD(day, -7, CURRENT_TIMESTAMP())
GROUP BY 1
ORDER BY 1;

-- Re-run only what failed last time, using that run's artifacts as --state:
-- EXECUTE DBT PROJECT CEDAR_SAFFRON_DB.DBT_OPS.CEDAR_SAFFRON_DBT
--   ARGS    = 'build --target prod --state ./imports/state/target --select result:error+ result:fail+'
--   IMPORTS = (SYSTEM$LOCATE_DBT_ARTIFACTS('<failed_query_id>') AS 'state');

-- -----------------------------------------------------------------------------
-- 5. Horizon lineage outside the dbt UI
--    Catalog > Database Explorer > CEDAR_SAFFRON_DB > MARTS > AGG_STORE_DAILY
--    > Lineage tab; pick NET_SALES and trace it back to RAW_POS_ORDER_LINES.UNIT_PRICE.
-- -----------------------------------------------------------------------------
