{#
    One row per exposed user per experiment, carrying every metric we read.
    Metrics are measured strictly after the first exposure timestamp.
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
)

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
