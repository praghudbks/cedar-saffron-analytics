-- Loyalty members (known guests). Behaviour lives in guest_360.
select
    m.member_id,
    m.enrolled_at_utc,
    m.home_store_id,
    s.store_name        as home_store_name,
    m.tier,
    m.email_sha256,
    m.birth_month,
    m.marketing_opt_in
from {{ ref('stg_loyalty__members') }} as m
left join {{ ref('stg_ref__stores') }} as s on s.store_id = m.home_store_id
