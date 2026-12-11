{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key=['business_date', 'store_id', 'channel_group', 'daypart'],
        on_schema_change='append_new_columns'
    )
}}

-- The store manager's daily scorecard: traffic x average check = sales, by
-- channel and daypart. Store counts (not ratios) so it can be summed upward;
-- ratios are provided for convenience at this grain only.
with orders as (
    select * from {{ ref('fct_orders') }}
    {{ incremental_window() }}
),

stores as (
    select store_id, comp_eligible_from from {{ ref('dim_store') }}
)

select
    o.business_date,
    o.store_id,
    o.channel_group,
    o.daypart,
    o.business_date >= s.comp_eligible_from                                 as is_comp_store,
    count_if(o.is_completed)                                                as transactions,
    sum(iff(o.is_completed, o.guest_count, 0))                              as guests,
    sum(iff(o.is_completed, o.gross_sales_amount, 0))                       as gross_sales,
    sum(iff(o.is_completed, o.discount_amount, 0))                          as discounts,
    sum(o.net_sales_amount)                                                 as net_sales,
    round(div0(sum(o.net_sales_amount), count_if(o.is_completed)), 2)       as average_check,
    count_if(o.is_completed and o.is_loyalty_order)                         as loyalty_transactions,
    sum(iff(o.is_loyalty_order, o.net_sales_amount, 0))                     as loyalty_net_sales,
    count_if(o.order_status = 'VOIDED')                                     as voided_checks,
    count_if(o.order_status = 'REFUNDED')                                   as refunded_checks,
    sum(o.refund_amount)                                                    as refunds,
    count_if(o.is_completed and o.quoted_prep_minutes is not null)          as timed_digital_orders,
    count_if(o.is_completed and o.is_late)                                  as late_digital_orders,
    sum(o.marketplace_commission_amount)                                    as marketplace_commission,
    sum(o.net_sales_after_commission)                                       as net_sales_after_commission,
    sum(iff(o.is_completed, o.food_cost_amount, 0))                         as food_cost,
    current_timestamp()                                                     as dbt_updated_at
from orders as o
left join stores as s on s.store_id = o.store_id
group by 1, 2, 3, 4, 5
