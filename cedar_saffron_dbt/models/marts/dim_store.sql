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
    dateadd(month, 12, open_date)   as comp_eligible_from,
    seat_count,
    drive_thru_lanes,
    tax_rate
from {{ ref('stg_ref__stores') }}
