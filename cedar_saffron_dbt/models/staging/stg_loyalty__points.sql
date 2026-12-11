select
    points_txn_id,
    member_id,
    order_id,
    upper(txn_type)         as txn_type,
    points,
    txn_at_utc
from {{ source('loyalty', 'raw_loyalty_points') }}
