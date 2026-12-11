{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key='order_id',
        on_schema_change='append_new_columns'
    )
}}

-- One row per check: sales, guest identity, tender, and for digital orders the
-- kitchen promise vs reality and marketplace commission.
with orders as (
    select * from {{ ref('stg_pos__orders') }}
    {{ incremental_window() }}
),

line_totals as (
    select
        order_id,
        sum(quantity)                                   as item_count,
        sum(food_cost_amount)                           as food_cost_amount,
        count_if(paid_modifier_count > 0)               as lines_with_paid_modifier
    from {{ ref('int_order_lines_enriched') }}
    {{ incremental_window() }}
    group by order_id
),

payments as (
    select
        order_id,
        max_by(tender_type, amount)                     as primary_tender_type,
        count(*)                                        as payment_count
    from {{ ref('stg_pos__payments') }}
    group by order_id
),

timeline as (
    select * from {{ ref('int_digital_order_timeline') }}
),

stores as (
    select store_id, timezone from {{ ref('stg_ref__stores') }}
),

localised as (
    select
        o.*,
        convert_timezone('UTC', s.timezone, o.opened_at_utc) as opened_at_local
    from orders as o
    left join stores as s on s.store_id = o.store_id
)

select
    o.order_id,
    o.store_id,
    o.business_date,
    o.opened_at_utc,
    o.opened_at_local,
    {{ daypart('o.opened_at_local') }}                                  as daypart,
    o.order_source,
    o.channel_group,
    o.fulfillment_type,
    o.terminal_id,
    o.order_status,
    o.order_status = 'COMPLETED'                                        as is_completed,
    o.loyalty_member_id,
    o.loyalty_member_id is not null                                     as is_loyalty_order,
    o.guest_count,
    lt.item_count,
    lt.lines_with_paid_modifier,
    o.subtotal_amount                                                   as gross_sales_amount,
    o.discount_type,
    o.discount_amount,
    iff(o.order_status = 'COMPLETED', o.subtotal_amount - o.discount_amount, 0)
                                                                        as net_sales_amount,
    o.tax_amount,
    o.tip_amount,
    o.refund_amount,
    o.total_amount,
    iff(o.order_status = 'VOIDED', 0, lt.food_cost_amount)              as food_cost_amount,
    p.primary_tender_type,
    p.payment_count,
    t.external_order_id,
    t.quoted_prep_minutes,
    t.actual_prep_minutes,
    t.is_late,
    t.handoff_wait_minutes,
    t.delivery_minutes,
    t.order_to_guest_minutes,
    t.commission_rate,
    iff(o.order_status = 'COMPLETED', coalesce(t.commission_amount, 0), 0)
                                                                        as marketplace_commission_amount,
    iff(o.order_status = 'COMPLETED', o.subtotal_amount - o.discount_amount, 0)
      - iff(o.order_status = 'COMPLETED', coalesce(t.commission_amount, 0), 0)
                                                                        as net_sales_after_commission,
    current_timestamp()                                                 as dbt_updated_at
from localised as o
left join line_totals as lt on lt.order_id = o.order_id
left join payments as p on p.order_id = o.order_id
left join timeline as t on t.order_id = o.order_id
