{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key='order_line_id',
        on_schema_change='append_new_columns'
    )
}}

-- Item-level sales (PMIX, attach rates, modifier revenue, food cost).
with lines as (
    select * from {{ ref('int_order_lines_enriched') }}
    {{ incremental_window() }}
)

select
    order_line_id,
    order_id,
    line_number,
    business_date,
    store_id,
    daypart,
    order_source,
    channel_group,
    order_status,
    order_status = 'COMPLETED'                      as is_completed,
    loyalty_member_id,
    item_id,
    item_name,
    category,
    is_limited_time,
    quantity,
    unit_price,
    current_list_price,
    modifier_amount,
    modifier_summary,
    paid_modifier_count,
    line_gross_amount                               as gross_sales_amount,
    discount_allocated_amount,
    net_sales_amount,
    iff(order_status = 'VOIDED', 0, food_cost_amount) as food_cost_amount,
    current_timestamp()                             as dbt_updated_at
from lines
