{#
    Sample Ratio Mismatch.

    Before reading any result, check that users actually landed in the
    variants in the ratio the design intended. If a 50/50 split comes back
    52/48 on a large sample, something upstream is broken -- a redirect
    dropping users, a bot filter applied unevenly, an SDK failing on one
    branch -- and the treatment effect is unreadable no matter how good
    the p-value looks.

    Chi-square, 1 degree of freedom, alarm at p < 0.001 (critical value 10.828).
    An experiment failing SRM must not be read. That is the whole point of
    putting this model upstream of the results table.
#}

with exposures as (
    select * from {{ ref('int_experiment_exposures') }}
),

counts as (
    select
        experiment_key,
        count(*)                                                   as n_total,
        sum(case when variant = 'control' then 1 else 0 end)       as n_control,
        sum(case when variant = 'treatment' then 1 else 0 end)     as n_treatment
    from exposures
    group by 1
),

chi_square as (
    select
        experiment_key,
        n_total,
        n_control,
        n_treatment,
        n_total / 2.0 as expected_per_variant,
        (
            power(n_control   - (n_total / 2.0), 2) / nullif(n_total / 2.0, 0)
          + power(n_treatment - (n_total / 2.0), 2) / nullif(n_total / 2.0, 0)
        ) as chi_square_statistic
    from counts
)

select
    experiment_key,
    n_total,
    n_control,
    n_treatment,
    round(n_control / nullif(n_total, 0), 4) as control_share,
    round(chi_square_statistic, 4)           as chi_square_statistic,
    {{ var('srm_chi_square_threshold') }}    as srm_threshold,
    chi_square_statistic > {{ var('srm_chi_square_threshold') }} as has_sample_ratio_mismatch,
    case
        when chi_square_statistic > {{ var('srm_chi_square_threshold') }}
            then 'DO NOT READ - sample ratio mismatch, investigate assignment pipeline'
        else 'OK - split is consistent with a 50/50 design'
    end as readout_guidance
from chi_square
