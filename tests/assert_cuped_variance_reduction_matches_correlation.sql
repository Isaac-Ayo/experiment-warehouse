-- CUPED theory says the variance of the adjusted estimator falls by
-- approximately corr(x, y)^2. Checking the model against the theory it claims
-- to implement is the only test here that would catch a sign error or a
-- transposed term in the adjustment -- those still produce plausible-looking
-- numbers, which is exactly what makes them dangerous.
--
-- The tolerance exists because theta is fitted on both arms pooled while the
-- variances are measured per arm, so the two quantities agree closely but not
-- exactly. It is far tighter than any real defect would be: flipping the sign
-- of theta drives variance_reduction negative and fails this by a wide margin.

select
    experiment_key,
    variance_reduction,
    covariate_correlation,
    power(covariate_correlation, 2) as implied_variance_reduction
from {{ ref('fct_experiment_results_cuped') }}
where abs(variance_reduction - power(covariate_correlation, 2)) > 0.01
