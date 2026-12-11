-- One row per POS check. Channel grouping is the standard language of
-- restaurant reporting: in-store, drive-thru, first-party digital, marketplace.
select
    order_id,
    store_id,
    business_date,
    terminal_id,
    upper(order_source)                                             as order_source,
    case
        when upper(order_source) in ('COUNTER', 'KIOSK')                 then 'IN_STORE'
        when upper(order_source) = 'DRIVE_THRU'                          then 'DRIVE_THRU'
        when upper(order_source) in ('APP', 'WEB')                       then 'DIGITAL_1P'
        when upper(order_source) in ('DOORDASH', 'UBER_EATS', 'GRUBHUB') then 'MARKETPLACE_3P'
        else 'UNKNOWN'
    end                                                             as channel_group,
    upper(fulfillment_type)                                         as fulfillment_type,
    opened_at_utc,
    closed_at_utc,
    guest_count,
    upper(order_status)                                             as order_status,
    nullif(trim(loyalty_member_id), '')                             as loyalty_member_id,
    nullif(upper(discount_type), '')                                as discount_type,
    subtotal_amount,
    coalesce(discount_amount, 0)                                    as discount_amount,
    coalesce(tax_amount, 0)                                         as tax_amount,
    coalesce(tip_amount, 0)                                         as tip_amount,
    total_amount,
    coalesce(refund_amount, 0)                                      as refund_amount,
    _loaded_at                                                      as loaded_at
from {{ source('pos', 'raw_pos_orders') }}
