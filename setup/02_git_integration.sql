/* =============================================================================
   02_git_integration.sql  -  let Snowsight Workspaces clone this repo from GitHub
   -----------------------------------------------------------------------------
   Needed only for the "Workspace from Git repository" path.
   Allows any repository under https://github.com/praghudbks (repo: cedar-saffron-analytics).
   Public repo: leave the SECRET section commented out.
   Private repo: create a fine-grained PAT (Contents: read/write), fill in the
   SECRET and uncomment ALLOWED_AUTHENTICATION_SECRETS.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

-- Private repos only ----------------------------------------------------------
-- CREATE OR REPLACE SECRET CEDAR_SAFFRON_DB.DBT_OPS.GITHUB_PAT
--   TYPE     = PASSWORD
--   USERNAME = 'praghudbks'
--   PASSWORD = '<personal-access-token>';
-- GRANT USAGE ON SECRET CEDAR_SAFFRON_DB.DBT_OPS.GITHUB_PAT TO ROLE CEDAR_DBT_ROLE;

CREATE OR REPLACE API INTEGRATION CEDAR_GITHUB_API_INTEGRATION
  API_PROVIDER         = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/praghudbks')
  -- ALLOWED_AUTHENTICATION_SECRETS = (CEDAR_SAFFRON_DB.DBT_OPS.GITHUB_PAT)
  ENABLED              = TRUE;

GRANT USAGE ON INTEGRATION CEDAR_GITHUB_API_INTEGRATION TO ROLE CEDAR_DBT_ROLE;

/* -----------------------------------------------------------------------------
   Optional: outbound access for dbt packages (dbt deps).
   This project has no packages.yml, so it is NOT required. Create it only when
   you add a package (e.g. dbt_utils), then pass the integration name in the
   Workspace "Deps" dialog and to `snow dbt deploy --external-access-integration`.
   ----------------------------------------------------------------------------- */
-- CREATE OR REPLACE NETWORK RULE CEDAR_SAFFRON_DB.DBT_OPS.DBT_HUB_NETWORK_RULE
--   MODE = EGRESS
--   TYPE = HOST_PORT
--   VALUE_LIST = ('hub.getdbt.com', 'codeload.github.com');
--
-- CREATE OR REPLACE EXTERNAL ACCESS INTEGRATION CEDAR_DBT_EXT_ACCESS
--   ALLOWED_NETWORK_RULES = (CEDAR_SAFFRON_DB.DBT_OPS.DBT_HUB_NETWORK_RULE)
--   ENABLED = TRUE;
--
-- GRANT USAGE ON INTEGRATION CEDAR_DBT_EXT_ACCESS TO ROLE CEDAR_DBT_ROLE;
