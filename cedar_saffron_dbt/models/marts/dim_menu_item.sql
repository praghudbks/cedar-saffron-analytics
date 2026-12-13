select
    item_id,
    item_name,
    category,
    list_price,
    food_cost,
    is_active,
    is_limited_time,
    launched_on,
    category in ('BOWLS', 'PITAS', 'PLATES', 'SALADS', 'KIDS') as is_entree,
    round(div0(food_cost, list_price), 4) as food_cost_pct
from {{ ref('stg_ref__menu_items') }}
