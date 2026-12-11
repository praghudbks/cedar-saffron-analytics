-- A POS check header must equal the sum of its lines (to the cent).
-- A mismatch means a partial sync or an item rung outside the menu.
select
    o.order_id,
    o.subtotal_amount,
    sum(l.line_gross_amount) as lines_total
from {{ ref('stg_pos__orders') }} as o
left join {{ ref('stg_pos__order_lines') }} as l on l.order_id = o.order_id
group by o.order_id, o.subtotal_amount
having abs(o.subtotal_amount - coalesce(sum(l.line_gross_amount), 0)) > 0.01
