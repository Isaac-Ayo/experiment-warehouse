-- The validity of CUPED rests on the covariate being measured before
-- randomisation. If a purchase from on or after assignment leaked into
-- pre_period_purchases, the adjustment could subtract part of the treatment
-- effect and bias the estimate toward zero -- silently, and in the direction
-- that makes a real effect look smaller.
--
-- Rather than recompute the covariate the same way the model does, which
-- would only restate it, this asserts the property that has to hold if the
-- two windows really are disjoint: a user's pre-period purchases plus their
-- post-exposure purchases can never exceed the purchases they actually made.
-- If the windows ever overlap, the same event is counted twice and the sum
-- goes over the total.

with per_user as (
    select
        m.experiment_key,
        m.user_id,
        m.pre_period_purchases,
        (
            select count(*)
            from {{ ref('stg_events') }} as e
            where e.user_id = m.user_id
              and e.event_name = 'purchase_completed'
              and e.event_at >= m.exposed_at
        ) as post_exposure_purchases,
        (
            select count(*)
            from {{ ref('stg_events') }} as e
            where e.user_id = m.user_id
              and e.event_name = 'purchase_completed'
        ) as total_purchases
    from {{ ref('int_user_metrics') }} as m
)

select
    experiment_key,
    user_id,
    pre_period_purchases,
    post_exposure_purchases,
    total_purchases
from per_user
where pre_period_purchases + post_exposure_purchases > total_purchases
   or pre_period_purchases < 0
