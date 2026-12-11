select
    item_id,
    item_name,
    category,
    category in ('BOWLS', 'PITAS', 'PLATES', 'SALADS', 'KIDS')     as is_entree,
    list_price,
    food_cost,
    round(div0(food_cost, list_price), 4)                           as food_cost_pct,
    is_active,
    is_limited_time,
    launched_on
from {{ ref('stg_ref__menu_items') }}
