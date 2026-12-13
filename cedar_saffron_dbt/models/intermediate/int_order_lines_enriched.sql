-- Every POS line with its check, store, menu item, local time and daypart.
-- The check-level discount is allocated to lines in proportion to line value,
-- so item-level net sales add up to check-level net sales.
with lines as (
    select * from {{ ref('stg_pos__order_lines') }}
),

orders as (
    select * from {{ ref('stg_pos__orders') }}
),

stores as (
    select
        store_id,
        timezone
    from {{ ref('stg_ref__stores') }}
),

menu as (
    select * from {{ ref('stg_ref__menu_items') }}
),

modifiers as (
    select
        order_line_id,
        listagg(modifier_name, ', ') within group (order by modifier_seq)
            as modifier_summary,
        count_if(is_paid_modifier) as paid_modifier_count
    from {{ ref('stg_pos__order_line_modifiers') }}
    group by order_line_id
),

joined as (
    select
        l.order_line_id,
        l.order_id,
        l.line_number,
        o.business_date,
        o.store_id,
        o.order_source,
        o.channel_group,
        o.fulfillment_type,
        o.order_status,
        o.loyalty_member_id,
        l.item_id,
        m.item_name,
        m.category,
        m.is_limited_time,
        l.quantity,
        l.unit_price,
        m.list_price as current_list_price,
        l.modifier_amount,
        mo.modifier_summary,
        l.line_gross_amount,
        o.discount_amount as order_discount_amount,
        convert_timezone('UTC', s.timezone, o.opened_at_utc) as opened_at_local,
        coalesce(mo.paid_modifier_count, 0) as paid_modifier_count,
        sum(l.line_gross_amount)
            over (partition by l.order_id)
            as order_gross_amount,
        l.quantity * m.food_cost as food_cost_amount
    from lines as l
    inner join orders as o on l.order_id = o.order_id
    left join stores as s on o.store_id = s.store_id
    left join menu as m on l.item_id = m.item_id
    left join modifiers as mo on l.order_line_id = mo.order_line_id
)

select
    joined.*,
    {{ daypart('opened_at_local') }} as daypart,
    round(
        div0(
            joined.order_discount_amount * joined.line_gross_amount,
            joined.order_gross_amount
        ),
        2
    )
        as discount_allocated_amount,
    iff(
        joined.order_status = 'COMPLETED',
        joined.line_gross_amount
        - round(
            div0(
                joined.order_discount_amount * joined.line_gross_amount,
                joined.order_gross_amount
            ),
            2
        ),
        0
    ) as net_sales_amount
from joined
