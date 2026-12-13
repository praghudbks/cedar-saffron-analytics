select
    store_id,
    store_name,
    city,
    state_code,
    region,
    timezone,
    open_date,
    seat_count,
    drive_thru_lanes,
    tax_rate,
    upper(store_format) as store_format
from {{ source('reference', 'raw_stores') }}
