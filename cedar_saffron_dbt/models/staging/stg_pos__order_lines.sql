-- One row per item on a check. unit_price is the price actually charged
-- (price at sale), which differs from today's menu list price.
select
    order_line_id,
    order_id,
    line_number,
    item_id,
    quantity,
    unit_price,
    coalesce(modifier_amount, 0)    as modifier_amount,
    line_gross_amount,
    modifiers,
    array_size(modifiers)           as modifier_count,
    _loaded_at                      as loaded_at
from {{ source('pos', 'raw_pos_order_lines') }}
