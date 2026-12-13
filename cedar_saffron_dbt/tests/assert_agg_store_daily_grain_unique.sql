-- The incremental MERGE key must stay unique.
select
    business_date,
    store_id,
    channel_group,
    daypart,
    count(*) as row_count
from {{ ref('agg_store_daily') }}
group by 1, 2, 3, 4
having count(*) > 1
