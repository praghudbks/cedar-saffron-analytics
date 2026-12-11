/* =============================================================================
   05_cicd_service_user.sql  -  keyless GitHub Actions -> Snowflake (OIDC / WIF)
   -----------------------------------------------------------------------------
   GitHub mints a short-lived OIDC token per workflow run; Snowflake trusts it
   for exactly one repo + GitHub environment. No password, key or PAT is stored
   in GitHub.

   SUBJECT format (repos created on/after 2026-07-15):
     repo:<org>@<owner_id>/<repo>@<repo_id>:environment:<environment>
   Get the IDs with:   gh api repos/<org>/<repo> --jq '.owner.id, .id'
   Older repos may use: repo:<org>/<repo>:environment:<environment>
   If login fails with error 394729, copy the subject from the error message
   into the ALTER USER at the bottom.
   ============================================================================= */

USE ROLE ACCOUNTADMIN;

CREATE USER IF NOT EXISTS GITHUB_ACTIONS_DBT_SVC
  TYPE = SERVICE
  WORKLOAD_IDENTITY = (
    TYPE    = OIDC
    ISSUER  = 'https://token.actions.githubusercontent.com'
    SUBJECT = 'repo:<org>@<owner_id>/<repo>@<repo_id>:environment:snowflake-demo'
  )
  DEFAULT_ROLE      = CEDAR_DBT_ROLE
  DEFAULT_WAREHOUSE = CEDAR_TRANSFORM_WH
  COMMENT = 'GitHub Actions deployer for Cedar & Saffron dbt project';

-- DEFAULT_ROLE does not grant the role
GRANT ROLE CEDAR_DBT_ROLE TO USER GITHUB_ACTIONS_DBT_SVC;

-- CEDAR_DBT_ROLE owns CEDAR_SAFFRON_DB.DBT_OPS (CREATE DBT PROJECT) and the prod
-- object (OWNERSHIP, needed to deploy a new version). In a client estate, split
-- this into a deploy-only role and a run role.

-- Only if your account restricts inbound IPs with a network policy:
-- CREATE NETWORK POLICY GITHUB_ACTIONS_POLICY
--   ALLOWED_NETWORK_RULE_LIST = ('SNOWFLAKE.NETWORK_SECURITY.GITHUBACTIONS_GLOBAL');
-- ALTER USER GITHUB_ACTIONS_DBT_SVC SET NETWORK_POLICY = GITHUB_ACTIONS_POLICY;

-- Fix a subject mismatch (error 394729):
-- ALTER USER GITHUB_ACTIONS_DBT_SVC SET WORKLOAD_IDENTITY = (
--   TYPE = OIDC
--   ISSUER = 'https://token.actions.githubusercontent.com'
--   SUBJECT = '<subject_from_error_message>');
