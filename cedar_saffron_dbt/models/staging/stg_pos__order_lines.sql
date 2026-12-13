-- One row per item on a check. unit_price is the price actually charged
-- (price at sale), which differs from today's menu list price.
select
    order_line_id,
    order_id,
    line_number,
    item_id,
    quantity,
    unit_price,
    line_gross_amount,
    modifiers,
    _loaded_at as loaded_at,
    coalesce(modifier_amount, 0) as modifier_amount,
    array_size(modifiers) as modifier_count
from {{ source('pos', 'raw_pos_order_lines') }}
