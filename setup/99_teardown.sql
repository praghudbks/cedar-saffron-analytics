/* =============================================================================
   99_teardown.sql  -  remove everything the demo created (stops credit burn)
   Delete the Snowsight workspace separately: Projects > Workspaces > (...) > Delete
   ============================================================================= */
USE ROLE ACCOUNTADMIN;

ALTER TASK IF EXISTS CEDAR_SAFFRON_DB.DBT_OPS.RUN_CEDAR_DBT_HOURLY SUSPEND;
DROP DATABASE    IF EXISTS CEDAR_SAFFRON_DB;          -- schemas, tables, DBT PROJECT objects, tasks
DROP INTEGRATION IF EXISTS CEDAR_GITHUB_API_INTEGRATION;
DROP INTEGRATION IF EXISTS CEDAR_DBT_EXT_ACCESS;
DROP USER        IF EXISTS GITHUB_ACTIONS_DBT_SVC;
DROP WAREHOUSE   IF EXISTS CEDAR_TRANSFORM_WH;
DROP ROLE        IF EXISTS CEDAR_ANALYST_ROLE;
DROP ROLE        IF EXISTS CEDAR_DBT_ROLE;
