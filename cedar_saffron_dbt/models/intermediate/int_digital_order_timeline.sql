-- Turns the stream of webhook events into one row per digital order with a
-- timestamp for every milestone, then measures promise vs reality.
with events as (
    select * from {{ ref('stg_digital__order_events') }}
    where order_id is not null
),

pivoted as (
    select
        order_id,
        max(platform)                                                       as platform,
        max(external_order_id)                                              as external_order_id,
        min(iff(event_type = 'ORDER_PLACED',    occurred_at_utc, null))     as placed_at_utc,
        min(iff(event_type = 'ORDER_ACCEPTED',  occurred_at_utc, null))     as accepted_at_utc,
        min(iff(event_type = 'ORDER_READY',     occurred_at_utc, null))     as ready_at_utc,
        min(iff(event_type = 'ORDER_PICKED_UP', occurred_at_utc, null))     as picked_up_at_utc,
        min(iff(event_type = 'ORDER_DELIVERED', occurred_at_utc, null))     as delivered_at_utc,
        min(iff(event_type = 'ORDER_CANCELLED', occurred_at_utc, null))     as cancelled_at_utc,
        max(quoted_prep_minutes)                                            as quoted_prep_minutes,
        max(commission_rate)                                                as commission_rate,
        max(commission_amount)                                              as commission_amount,
        count(*)                                                            as event_count
    from events
    group by order_id
)

select
    pivoted.*,
    round(datediff(second, placed_at_utc, accepted_at_utc) / 60, 1)         as accept_minutes,
    round(datediff(second, placed_at_utc, ready_at_utc) / 60, 1)            as actual_prep_minutes,
    ready_at_utc > dateadd(minute, quoted_prep_minutes, placed_at_utc)      as is_late,
    round(datediff(second, ready_at_utc, picked_up_at_utc) / 60, 1)         as handoff_wait_minutes,
    round(datediff(second, picked_up_at_utc, delivered_at_utc) / 60, 1)     as delivery_minutes,
    round(datediff(second, placed_at_utc,
                   coalesce(delivered_at_utc, picked_up_at_utc)) / 60, 1)   as order_to_guest_minutes
from pivoted
