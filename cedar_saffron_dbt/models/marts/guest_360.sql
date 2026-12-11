-- One row per loyalty member: what a CDP would show a marketer.
-- RFM = Recency, Frequency, Monetary, each scored 1 (low) to 5 (high) against
-- all members who visited, then mapped to an actionable segment.
with visits as (
    select * from {{ ref('fct_orders') }}
    where is_completed and is_loyalty_order
),

as_of as (
    select max(business_date) as as_of_date from {{ ref('fct_orders') }}
),

per_guest as (
    select
        loyalty_member_id                       as member_id,
        min(business_date)                      as first_visit_date,
        max(business_date)                      as last_visit_date,
        count(*)                                as visits,
        sum(net_sales_amount)                   as lifetime_net_sales,
        round(avg(net_sales_amount), 2)         as average_check,
        count(distinct store_id)                as stores_visited,
        round(div0(count_if(channel_group = 'DIGITAL_1P'), count(*)), 3)
                                                as digital_share
    from visits
    group by loyalty_member_id
),

favourite_category as (
    select loyalty_member_id as member_id, category as favourite_category
    from {{ ref('fct_order_lines') }}
    where is_completed and loyalty_member_id is not null and category is not null
    group by loyalty_member_id, category
    qualify row_number() over (partition by loyalty_member_id order by sum(quantity) desc, category) = 1
),

points as (
    select member_id, sum(points) as points_balance
    from {{ ref('stg_loyalty__points') }}
    group by member_id
),

scored as (
    select
        g.*,
        a.as_of_date,
        datediff(day, g.last_visit_date, a.as_of_date)                       as days_since_last_visit,
        ntile(5) over (order by datediff(day, g.last_visit_date, a.as_of_date) desc) as recency_score,
        ntile(5) over (order by g.visits)                                    as frequency_score,
        ntile(5) over (order by g.lifetime_net_sales)                        as monetary_score
    from per_guest as g
    cross join as_of as a
)

select
    d.member_id,
    d.tier,
    d.home_store_id,
    d.home_store_name,
    d.enrolled_at_utc,
    d.marketing_opt_in,
    s.first_visit_date,
    s.last_visit_date,
    s.days_since_last_visit,
    coalesce(s.visits, 0)                   as visits,
    coalesce(s.lifetime_net_sales, 0)       as lifetime_net_sales,
    s.average_check,
    s.stores_visited,
    s.digital_share,
    f.favourite_category,
    coalesce(p.points_balance, 0)           as points_balance,
    s.recency_score,
    s.frequency_score,
    s.monetary_score,
    case
        when s.member_id is null                                            then 'NO_VISITS_IN_WINDOW'
        when s.days_since_last_visit > {{ var('lapsed_after_days') }}       then 'LAPSED'
        when datediff(day, s.first_visit_date, s.as_of_date) <= 30
             and s.visits <= 2                                              then 'NEW'
        when s.recency_score >= 4 and s.frequency_score >= 4                then 'CHAMPION'
        when s.frequency_score >= 4                                         then 'LOYAL_REGULAR'
        when s.recency_score <= 2 and s.frequency_score >= 3                then 'AT_RISK'
        else 'OCCASIONAL'
    end                                     as rfm_segment
from {{ ref('dim_guest') }} as d
left join scored as s on s.member_id = d.member_id
left join favourite_category as f on f.member_id = d.member_id
left join points as p on p.member_id = d.member_id
