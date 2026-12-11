select
    item_id,
    item_name,
    upper(category)         as category,
    list_price,
    food_cost,
    is_active,
    is_limited_time,
    launched_on
from {{ source('reference', 'raw_menu_items') }}
