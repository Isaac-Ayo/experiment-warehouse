{#
    One row per exposed user per experiment, carrying every metric we read.
    Metrics are measured strictly after the first exposure timestamp.

    pre_period_purchases is the exception, and deliberately so. It is the
    CUPED covariate, and it is measured in the window ending at ASSIGNMENT,
    not exposure. Assignment is the moment randomisation happens, so anything
    before it cannot have been touched by the treatment. A covariate the
    treatment could move would let the adjustment quietly subtract part of
    the effect you are trying to measure.
#}

with exposures as (
    select * from {{ ref('int_experiment_exposures') }}
),

events as (
    select * from {{ ref('stg_events') }}
),

joined as (
    select
        x.experiment_key,
        x.user_id,
        x.variant,
        x.exposed_at,
        e.event_name,
        e.event_at,
        e.revenue_amount
    from exposures as x
    left join events as e
        on x.user_id = e.user_id
        and e.event_at >= x.exposed_at
),

in_experiment as (
    select
        experiment_key,
        user_id,
        variant,
        exposed_at,

        -- primary metric
        max(case when event_name = 'purchase_completed' then 1 else 0 end) as converted,

        -- secondary metric
        sum(case when event_name = 'purchase_completed' then revenue_amount else 0 end) as revenue,

        -- guardrail: this must NOT rise. A treatment that lifts conversion while
        -- driving support load is not a win, it is a cost transfer.
        max(case when event_name = 'support_ticket_created' then 1 else 0 end) as raised_support_ticket

    from joined
    group by 1, 2, 3, 4
),

pre_period as (
    select
        x.experiment_key,
        x.user_id,
        count(e.event_id) as pre_period_purchases
    from exposures as x
    left join events as e
        on x.user_id = e.user_id
        and e.event_name = 'purchase_completed'
        and e.event_at < x.assigned_at
        and e.event_at >= {{ dbt.dateadd('day', -1 * var('cuped_lookback_days'), 'x.assigned_at') }}
    group by 1, 2
)

select
    m.experiment_key,
    m.user_id,
    m.variant,
    m.exposed_at,
    m.converted,
    m.revenue,
    m.raised_support_ticket,
    coalesce(p.pre_period_purchases, 0) as pre_period_purchases
from in_experiment as m
left join pre_period as p
    on m.experiment_key = p.experiment_key
    and m.user_id = p.user_id
