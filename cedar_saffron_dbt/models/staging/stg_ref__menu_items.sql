select
    item_id,
    item_name,
    list_price,
    food_cost,
    is_active,
    is_limited_time,
    launched_on,
    upper(category) as category
from {{ source('reference', 'raw_menu_items') }}
