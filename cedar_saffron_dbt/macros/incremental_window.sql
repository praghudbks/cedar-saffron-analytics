{#-
  WHERE clause for incremental models: on incremental runs, re-read only the
  last `lookback_days` business dates (relative to what is already loaded).
  On the first run / --full-refresh it renders nothing, so all history loads.
-#}
{% macro incremental_window(date_column='business_date') -%}
    {%- if is_incremental() %}
    where {{ date_column }} >= (
        select dateadd(day, -{{ var('lookback_days') }}, max(business_date)) from {{ this }}
    )
    {%- endif %}
{%- endmacro %}
