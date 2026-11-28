-- The query a PM actually wants. Health first, then the numbers,
-- with the guardrail on the same screen as the primary metric.
select
    h.experiment_key,
    h.readout_guidance,
    h.n_control,
    h.n_treatment,
    r.metric_name,
    r.control_rate,
    r.treatment_rate,
    r.relative_lift,
    r.p_value,
    r.ci_95_lower,
    r.ci_95_upper,
    r.interpretation
from {{ ref('fct_experiment_health') }} as h
left join {{ ref('fct_experiment_results') }} as r
    on h.experiment_key = r.experiment_key
order by h.experiment_key, r.metric_name
