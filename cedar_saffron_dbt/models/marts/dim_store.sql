-- Stores and the date each one enters the comparable-store ("comp") base.
select
    store_id,
    store_name,
    city,
    state_code,
    region,
    timezone,
    store_format,
    open_date,
    seat_count,
    drive_thru_lanes,
    tax_rate,
    dateadd(month, 12, open_date) as comp_eligible_from
from {{ ref('stg_ref__stores') }}
