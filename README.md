# Cedar & Saffron Kitchen — analytics on dbt Projects on Snowflake

Cedar & Saffron Kitchen is a **fictional** fast-casual Mediterranean chain (12 US stores). This repository shows how a restaurant brand's POS, digital-ordering, loyalty and store data become trusted analytics. The pipeline is built with dbt running natively in Snowflake: developed in Snowsight Workspaces, deployed as a `DBT PROJECT` object, scheduled with a Snowflake Task, and shipped through GitHub Actions using the `snow dbt` CLI.

## Repository layout

```text
cedar-saffron-analytics/
├── setup/                              SQL run in Snowsight, in numeric order
│   ├── 01_bootstrap.sql                roles, warehouse, schemas, RAW tables, data simulator, history load
│   ├── 02_git_integration.sql          API integration so a Workspace can clone this repo
│   ├── 03_execute_and_schedule.sql     EXECUTE DBT PROJECT, Task, run history, artifacts, cost tags
│   ├── 04_live_demo_incremental.sql    scripted live demo: new day, late syncs, bad-data gate
│   ├── 05_cicd_service_user.sql        keyless (OIDC) service user for GitHub Actions
│   └── 99_teardown.sql                 drops everything
├── cedar_saffron_dbt/                  the dbt project (deploy THIS folder)
│   ├── dbt_project.yml                 layer configs, vars, query tag, grants
│   ├── dbt_projects_profiles.yml       Snowflake-only profile: targets dev / ci / prod
│   ├── .sqlfluff                       SQL style rules (SQLFluff, Snowflake dialect)
│   ├── macros/                         schema routing, daypart, incremental window
│   ├── models/staging/                 one view per source table, plus sources
│   ├── models/intermediate/            joins and event pivots
│   ├── models/marts/                   facts, dimensions, store scorecard, guest 360
│   └── tests/                          singular business-rule tests
└── .github/workflows/
    ├── dbt_ci.yml                      PR: deploy tester object, build into CI schema
    └── dbt_cd.yml                      merge to main: redeploy prod object, build prod
```

## Design

### Sources (`CEDAR_SAFFRON_DB.RAW`)
Each table is shaped like the system that produces it.

| System | Tables | Notes |
|---|---|---|
| POS | `RAW_POS_ORDERS`, `RAW_POS_ORDER_LINES`, `RAW_POS_PAYMENTS` | Header / line / tender. `unit_price` is the price at sale; modifiers are a JSON array. |
| Digital ordering & marketplaces | `RAW_DIGITAL_ORDER_EVENTS` | Webhook JSON in a VARIANT column, delivered at-least-once (duplicates exist). |
| Loyalty | `RAW_LOYALTY_MEMBERS`, `RAW_LOYALTY_POINTS` | Hashed email, opt-in flag, points earn/redeem ledger. |
| Reference | `RAW_STORES`, `RAW_MENU_ITEMS` | Store master (time zone, format, open date) and menu master (PLU, list price, food cost). |

`CEDAR_SAFFRON_DB.DATAGEN` holds the simulator that fills RAW: `GENERATE_TRADING` and `RESET_TO_BASELINE`. It stands in for real ingestion (connectors, Snowpipe, webhooks), and dbt never reads it. Generation is deterministic, so every run produces identical data.

### Models

| Layer | Models | Grain / purpose |
|---|---|---|
| staging (views) | `stg_pos__orders`, `stg_pos__order_lines`, `stg_pos__order_line_modifiers`, `stg_pos__payments`, `stg_digital__order_events`, `stg_loyalty__members`, `stg_loyalty__points`, `stg_ref__stores`, `stg_ref__menu_items` | 1:1 with sources: rename, type, standardise channel and tender groups, flatten modifiers, parse and deduplicate events |
| intermediate (views) | `int_order_lines_enriched` | line + check + store + menu: local time, daypart, discount allocated to lines, net sales, food cost |
| | `int_digital_order_timeline` | one row per digital order: milestone times, quoted vs actual prep, commission |
| marts (tables) | `dim_store`, `dim_menu_item`, `dim_guest` | descriptive dimensions; `dim_store.comp_eligible_from` drives comp-store logic |
| | `fct_order_lines` (incremental) | one item on one check |
| | `fct_orders` (incremental) | one check |
| | `agg_store_daily` (incremental) | business_date × store × channel_group × daypart scorecard |
| | `guest_360` | one loyalty member: visits, value, points balance, RFM segment |

Restaurant terms used in model and column names (business date, daypart, comp store, RFM, marketplace commission and so on) are explained in `restaurant_tech_domain_glossary.md`, which sits next to the Show & Tell guide outside this repository.

### Conventions
- **Time.** RAW timestamps are UTC (`*_utc`). Local time is derived with the store's IANA time zone. Reporting uses the POS `business_date`, never `DATE(timestamp)`.
- **Money.** Net sales = gross − discounts (incl. comps), and only for completed checks. Tax, tips and refunds are separate columns. Check-level discounts are allocated to lines pro rata; rounding can leave cents of difference between line and check totals.
- **Schema routing.** `macros/generate_schema_name.sql` sends every model to the target's schema on `dev`/`ci` (`DEV`, `CI`), and to `STAGING`/`INTERMEDIATE`/`MARTS` on `prod`. The default target is `dev`, so production commands always pass `--target prod`.
- **Incremental strategy.** Incremental marts re-read the last `lookback_days` business dates (var, default 3) via `macros/incremental_window.sql` and MERGE on their grain key. Older days change only with a wider `--vars "{lookback_days: N}"` or `--full-refresh`. `guest_360` is a full rebuild because RFM scores are relative to all guests.
- **Quality gates.** Key, accepted-value and relationship tests sit in each layer's `_*.yml`; business rules live in `tests/`. `dbt build` skips everything downstream of a failing test. The event-to-order relationship test is a *warning*, because webhook events can legitimately arrive before the POS check.
- **Snowflake specifics.** Marts are permanent (`transient: false`) to keep Fail-safe, every query carries `query_tag = cedar_saffron_dbt` so its queries can be found in query history, and dbt grants `SELECT` on marts to `CEDAR_ANALYST_ROLE`.
- **Security.** `CEDAR_DBT_ROLE` owns the database, the `DBT PROJECT` objects and the Task, and is the profile role. Every run is checked against both the calling role (which needs `USAGE` on the object) and the profile role. A client estate would split deploy, run and read roles.
- **dbt version.** Generic-test inputs (`values`, `to`, `field`) sit directly under the test name, which every dbt Core version Snowflake offers accepts. dbt 1.10+ prints a deprecation warning for this style, and dbt Fusion requires the nested `arguments:` form; move to it before switching a project to Fusion or once no environment runs dbt older than 1.10.5. Pin a version from `SELECT SYSTEM$SUPPORTED_DBT_VERSIONS();` in the Workspace environment, the deploy dialog and the GitHub variable `DBT_VERSION`.

## How to…

**Stand the environment up from nothing.** Run `setup/01_bootstrap.sql` as ACCOUNTADMIN. Then create a Workspace, either *From Git repository* (run `02_git_integration.sql` first) or from the dbt project template with these files copied in. Set the active role to `CEDAR_DBT_ROLE`, select project `cedar_saffron_dbt` and profile `dev`, and run **Build**.

**Deploy to production by hand.** In the Workspace, go to **Connect › Deploy dbt project**. Choose `CEDAR_SAFFRON_DB` / `DBT_OPS`, create the object `CEDAR_SAFFRON_DBT`, and deploy while the active role is `CEDAR_DBT_ROLE`. Then work through `03_execute_and_schedule.sql`.

**Deploy from CI/CD.** Run `05_cicd_service_user.sql` with your repo's OIDC subject. In GitHub, create the environment `snowflake-demo`, the secret `SNOWFLAKE_ACCOUNT` (`<org>-<account>`) and the variable `DBT_VERSION`. Pull requests then run `dbt_ci.yml`, and merges to `main` run `dbt_cd.yml`. Never add `--force` to the prod deploy: it recreates the object and drops its run history.

**Roll back a bad deploy.** A deploy replaces the object's LIVE version, so Git is the version history. Revert the merge commit on `main` with `git revert`, open a PR and merge it; CD redeploys the previous code and `last_deployed_from` shows the revert commit. Don't redeploy with `--force`.

**Keep SQL style warnings at zero.** The Workspace editor underlines SQL that breaks SQLFluff's style rules (codes such as LT01, LT05, ST06). `cedar_saffron_dbt/.sqlfluff` holds the project's settings: Snowflake dialect, the Jinja templater with this project's macros, 80-character lines. Before opening a PR, from `cedar_saffron_dbt/` run `pip install sqlfluff`, then `sqlfluff lint models tests`; `sqlfluff fix models tests` corrects most findings. Where a rule must be broken on purpose, end that line with `-- noqa: <code>` and say why in a comment above it. The Workspace linter does not expand project macros: it reads each macro call as a plain name. So place a macro call where a plain name is valid SQL, as in `where {{ incremental_window() }}` or `{{ daypart(...) }} as daypart`; a call standing alone on its own line after `from` is read as a table alias and reported as an indentation error.

**Simulate more trading.**
- New day(s): `CALL CEDAR_SAFFRON_DB.DATAGEN.GENERATE_TRADING('<from>'::DATE, '<to>'::DATE, 'LIVE');`
- An offline terminal syncing old checks: `CALL ...GENERATE_TRADING('<date>'::DATE, '<date>'::DATE, 'LATE_SYNC', '<store_id>', <checks>);`
- Back to the history baseline: `CALL CEDAR_SAFFRON_DB.DATAGEN.RESET_TO_BASELINE();`, then a prod build with `--full-refresh`.

**Add a store or menu item.** Insert into `RAW_STORES` (plus a `DATAGEN.STORE_PROFILE` row) or `RAW_MENU_ITEMS` (plus `DATAGEN.MENU_WEIGHT_INPUT` rows, then rebuild `MENU_WEIGHTS` with its statement in `01_bootstrap.sql`). Re-generate the affected dates.

**Add a dbt package.** Create the external access integration that is commented out in `02_git_integration.sql`. Add `packages.yml`, run **Deps** in the Workspace with that integration, and add `--external-access-integration CEDAR_DBT_EXT_ACCESS` to both `snow dbt deploy` commands.

**Recover a failed scheduled run.** Find the failed query id in `DBT_PROJECT_EXECUTION_HISTORY`, then re-run with `--select result:error+ result:fail+` and that run's artifacts as `--state`. The template is in `03_execute_and_schedule.sql` §4.

**Reprocess history after a very late feed.** Run `build --target prod --vars "{lookback_days: N}"` with N large enough to cover the gap, or use `--full-refresh`.

**See what the pipeline costs.** `CEDAR_TRANSFORM_WH` serves only this pipeline (builds, the Task, CI/CD), so its metered credits in `SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY` are the pipeline's cost; the query is in `03_execute_and_schedule.sql` §4. Use the query tag to find the individual queries behind an expensive day. Queries run inside `EXECUTE DBT PROJECT` may not appear in `QUERY_ATTRIBUTION_HISTORY`, so don't rely on per-query credits for this pipeline.

**Stop spending credits.** Suspend `RUN_CEDAR_DBT_HOURLY` between rehearsals. To remove everything, run `99_teardown.sql`.
