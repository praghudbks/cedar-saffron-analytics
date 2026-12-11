-- Webhook events parsed out of raw JSON. Webhooks are delivered
-- "at least once", so the same eventId can arrive twice: keep the first copy.
with parsed as (

    select
        event_id,
        received_at,
        payload:eventType::string                                   as event_type,
        try_to_timestamp_ntz(payload:occurredAt::string,
                             'YYYY-MM-DD"T"HH24:MI:SS"Z"')          as occurred_at_utc,
        payload:source::string                                      as event_source,
        payload:order.posOrderId::string                            as order_id,
        payload:order.externalOrderId::string                       as external_order_id,
        upper(payload:order.platform::string)                       as platform,
        upper(payload:order.fulfillment::string)                    as fulfillment_type,
        payload:store.storeId::string                               as store_id,
        payload:quote.prepMinutes::number                           as quoted_prep_minutes,
        payload:financials.subtotal::number(12, 2)                  as platform_subtotal,
        payload:financials.commissionRate::number(6, 4)             as commission_rate,
        payload:financials.commissionAmount::number(12, 2)          as commission_amount
    from {{ source('digital_ordering', 'raw_digital_order_events') }}

)

select *
from parsed
qualify row_number() over (partition by event_id order by received_at) = 1
