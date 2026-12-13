select
    points_txn_id,
    member_id,
    order_id,
    points,
    txn_at_utc,
    upper(txn_type) as txn_type
from {{ source('loyalty', 'raw_loyalty_points') }}
