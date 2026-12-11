select
    store_id,
    store_name,
    city,
    state_code,
    region,
    timezone,
    upper(store_format)     as store_format,
    open_date,
    seat_count,
    drive_thru_lanes,
    tax_rate
from {{ source('reference', 'raw_stores') }}
