{#-
  Filter condition for incremental models, used as: where {{ incremental_window() }}
  On incremental runs it keeps only the last `lookback_days` business dates
  (relative to what is already loaded). On the first run or --full-refresh it
  renders `true`, so all history loads.
-#}
{% macro incremental_window(date_column='business_date') -%}
    {%- if is_incremental() -%}
        {{ date_column }} >= (
            select dateadd(day, -{{ var('lookback_days') }}, max(business_date))
            from {{ this }}
        )
    {%- else -%}
        true
    {%- endif -%}
{%- endmacro %}
