select
    member_id,
    enrolled_at_utc,
    home_store_id,
    upper(tier)             as tier,
    email_sha256,
    birth_month,
    marketing_opt_in
from {{ source('loyalty', 'raw_loyalty_members') }}
