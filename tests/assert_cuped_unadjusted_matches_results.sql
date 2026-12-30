-- The unadjusted side of the CUPED table has to be the same readout as
-- fct_experiment_results for the conversion metric. If the two drift apart,
-- the models are reading different populations and the variance reduction is
-- being measured against the wrong baseline -- which would make every
-- comparison in the CUPED table meaningless while still looking precise.
--
-- Only the point estimate and interval are compared. The p-values are
-- deliberately NOT compared: fct_experiment_results uses the pooled standard
-- error, which is correct for testing H0, while the CUPED table uses the
-- unpooled one so that adjusted and unadjusted are like-for-like.

with base as (
    select
        experiment_key,
        absolute_lift,
        ci_95_lower,
        ci_95_upper
    from {{ ref('fct_experiment_results') }}
    where metric_name = 'conversion'
),

cuped as (
    select
        experiment_key,
        absolute_lift,
        ci_95_lower,
        ci_95_upper
    from {{ ref('fct_experiment_results_cuped') }}
)

select
    b.experiment_key,
    b.absolute_lift as base_lift,
    c.absolute_lift as cuped_table_lift
from base as b
inner join cuped as c
    on b.experiment_key = c.experiment_key
where abs(b.absolute_lift - c.absolute_lift) > 0.000005
   or abs(b.ci_95_lower - c.ci_95_lower) > 0.000005
   or abs(b.ci_95_upper - c.ci_95_upper) > 0.000005
