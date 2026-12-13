select
    payment_id,
    order_id,
    card_brand,
    amount,
    paid_at_utc,
    upper(tender_type) as tender_type,
    case
        when upper(tender_type) in ('CREDIT_CARD', 'DEBIT_CARD') then 'CARD'
        when
            upper(tender_type) in ('APPLE_PAY', 'GOOGLE_PAY')
            then 'MOBILE_WALLET'
        when upper(tender_type) = 'APP_STORED_VALUE' then 'STORED_VALUE'
        when upper(tender_type) = 'GIFT_CARD' then 'GIFT_CARD'
        when upper(tender_type) = 'CASH' then 'CASH'
        when upper(tender_type) = 'MARKETPLACE' then 'MARKETPLACE'
        else 'OTHER'
    end as tender_group,
    coalesce(tip_amount, 0) as tip_amount
from {{ source('pos', 'raw_pos_payments') }}
