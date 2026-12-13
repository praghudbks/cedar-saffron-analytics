select
    member_id,
    enrolled_at_utc,
    home_store_id,
    email_sha256,
    birth_month,
    marketing_opt_in,
    upper(tier) as tier
from {{ source('loyalty', 'raw_loyalty_members') }}
