-- Discounts and comps can zero a check, never push it below zero.
select
    order_id,
    gross_sales_amount,
    discount_amount,
    net_sales_amount
from {{ ref('fct_orders') }}
where net_sales_amount < 0
