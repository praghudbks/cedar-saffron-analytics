-- One row per modifier ("Add Feta", "No Onion") flattened out of the JSON array
-- on each order line.
select
    l.order_line_id,
    l.order_id,
    m.index                                     as modifier_seq,
    m.value:modifier::string                    as modifier_name,
    m.value:price::number(10, 2)                as modifier_price,
    m.value:price::number(10, 2) > 0            as is_paid_modifier
from {{ source('pos', 'raw_pos_order_lines') }} as l,
     lateral flatten(input => l.modifiers) as m
