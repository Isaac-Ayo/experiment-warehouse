-- Sanity check on the interval arithmetic: the observed difference must
-- always sit inside its own confidence interval.
select
    experiment_key,
    metric_name,
    absolute_lift,
    ci_95_lower,
    ci_95_upper
from {{ ref('fct_experiment_results') }}
where absolute_lift < ci_95_lower
   or absolute_lift > ci_95_upper
