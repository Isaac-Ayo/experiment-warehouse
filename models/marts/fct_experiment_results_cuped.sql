{#
    CUPED (Controlled-experiment Using Pre-Experiment Data) on the primary
    conversion metric, reported next to the unadjusted estimate so the
    variance reduction is visible rather than asserted.

    The idea. Much of the variation in whether a user converts has nothing to
    do with the treatment -- it is just who the user already was. If you can
    measure that from before randomisation, you can subtract it and be left
    with a cleaner view of the effect. For each user:

        y_cuped = y - theta * (x - mean(x))        theta = cov(y, x) / var(x)

    theta is fitted once per experiment across BOTH arms. Fitting it per arm
    would let the adjustment absorb part of the treatment effect itself.
    Subtracting a constant times a mean-centred pre-treatment covariate leaves
    the expected difference between arms unchanged, so the estimate stays
    unbiased while its variance falls by roughly corr(x, y)^2.

    The guard. CUPED is only valid when the covariate is balanced across arms,
    which randomisation should give you for free since x predates assignment.
    When it is not balanced, the adjustment is moving the estimate for a
    reason that has nothing to do with the treatment. So this model computes
    covariate_balance_z and blocks the adjusted readout past the same
    p < 0.001 bar the SRM check uses -- the same discipline, one layer down.

    se_cuped uses the unpooled standard error of the adjusted values, which is
    the like-for-like comparison against se_unadjusted: at theta = 0 the two
    are identical, so variance_reduction is a real ratio and not an artefact
    of changing estimators. theta is treated as known; the error from
    estimating it is of order 1/n and negligible here.
#}

with user_metrics as (
    select
        experiment_key,
        user_id,
        variant,
        converted as y,
        pre_period_purchases as x
    from {{ ref('int_user_metrics') }}
),

health as (
    select
        experiment_key,
        has_sample_ratio_mismatch
    from {{ ref('fct_experiment_health') }}
),

-- theta is fitted on both arms together, per experiment.
theta as (
    select
        experiment_key,
        avg(x) as covariate_mean,
        -- theta = cov(y, x) / var(x). Falls back to 0 when the covariate is
        -- constant, which makes the adjusted readout collapse to the
        -- unadjusted one rather than divide by zero.
        coalesce(
            (avg(x * y) - avg(x) * avg(y))
            / nullif(avg(x * x) - avg(x) * avg(x), 0),
            0
        ) as theta,
        coalesce(
            (avg(x * y) - avg(x) * avg(y))
            / nullif(
                sqrt(avg(x * x) - avg(x) * avg(x))
                * sqrt(avg(y * y) - avg(y) * avg(y)), 0
            ),
            0
        ) as covariate_correlation
    from user_metrics
    group by 1
),

adjusted as (
    select
        u.experiment_key,
        u.variant,
        u.y,
        u.x,
        u.y - t.theta * (u.x - t.covariate_mean) as y_cuped
    from user_metrics as u
    inner join theta as t
        on u.experiment_key = t.experiment_key
),

by_variant as (
    select
        experiment_key,
        variant,
        count(*)                                        as n_users,
        avg(y)                                          as y_mean,
        avg(y * y) - avg(y) * avg(y)                    as y_var,
        avg(y_cuped)                                    as y_cuped_mean,
        avg(y_cuped * y_cuped) - avg(y_cuped) * avg(y_cuped) as y_cuped_var,
        avg(x)                                          as x_mean,
        avg(x * x) - avg(x) * avg(x)                    as x_var
    from adjusted
    group by 1, 2
),

paired as (
    select
        c.experiment_key,
        c.n_users as control_n,
        t.n_users as treatment_n,

        t.y_mean - c.y_mean             as absolute_lift,
        t.y_cuped_mean - c.y_cuped_mean as cuped_absolute_lift,
        c.y_cuped_mean                  as control_cuped_mean,

        sqrt(c.y_var / nullif(c.n_users, 0) + t.y_var / nullif(t.n_users, 0)) as se_unadjusted,
        sqrt(
            c.y_cuped_var / nullif(c.n_users, 0)
            + t.y_cuped_var / nullif(t.n_users, 0)
        ) as se_cuped,

        -- Is the pre-treatment covariate actually balanced across the arms?
        (t.x_mean - c.x_mean)
        / nullif(sqrt(c.x_var / nullif(c.n_users, 0) + t.x_var / nullif(t.n_users, 0)), 0)
            as covariate_balance_z
    from by_variant as c
    inner join by_variant as t
        on c.experiment_key = t.experiment_key
        and t.variant = 'treatment'
    where c.variant = 'control'
),

statistics as (
    select
        p.*,
        th.theta,
        th.covariate_correlation,
        p.absolute_lift      / nullif(p.se_unadjusted, 0) as z_unadjusted,
        p.cuped_absolute_lift / nullif(p.se_cuped, 0)     as cuped_z_statistic,
        1 - power(p.se_cuped, 2) / nullif(power(p.se_unadjusted, 2), 0) as variance_reduction,
        1 - p.se_cuped / nullif(p.se_unadjusted, 0) as ci_narrowing
    from paired as p
    inner join theta as th
        on p.experiment_key = th.experiment_key
),

final as (
    select
        s.experiment_key,
        'conversion' as metric_name,
        s.control_n,
        s.treatment_n,

        round(s.absolute_lift, 5) as absolute_lift,
        round(s.absolute_lift - 1.959964 * s.se_unadjusted, 5) as ci_95_lower,
        round(s.absolute_lift + 1.959964 * s.se_unadjusted, 5) as ci_95_upper,
        round({{ two_sided_p_value('s.z_unadjusted') }}, 5) as unadjusted_p_value,

        round(s.cuped_absolute_lift, 5) as cuped_absolute_lift,
        round(s.cuped_absolute_lift / nullif(s.control_cuped_mean, 0), 5) as cuped_relative_lift,
        round(s.cuped_absolute_lift - 1.959964 * s.se_cuped, 5) as cuped_ci_95_lower,
        round(s.cuped_absolute_lift + 1.959964 * s.se_cuped, 5) as cuped_ci_95_upper,
        round(s.cuped_z_statistic, 4) as cuped_z_statistic,
        round({{ two_sided_p_value('s.cuped_z_statistic') }}, 5) as cuped_p_value,

        round(s.theta, 5)                 as theta,
        round(s.covariate_correlation, 5) as covariate_correlation,
        round(s.variance_reduction, 5)    as variance_reduction,
        round(s.ci_narrowing, 5)          as ci_narrowing,
        round(s.covariate_balance_z, 4)   as covariate_balance_z,

        -- Readable only if the experiment itself is readable AND the covariate
        -- is balanced. Both have to hold; either one failing makes the
        -- adjusted number worse than useless, because it looks precise.
        (
            not h.has_sample_ratio_mismatch
            and power(s.covariate_balance_z, 2) < {{ var('srm_chi_square_threshold') }}
        ) as is_readable,

        case
            when h.has_sample_ratio_mismatch
                then 'BLOCKED - sample ratio mismatch'
            when power(s.covariate_balance_z, 2) >= {{ var('srm_chi_square_threshold') }}
                then 'BLOCKED - pre-period covariate is imbalanced between arms'
            when {{ two_sided_p_value('s.cuped_z_statistic') }} < 0.05 and s.cuped_absolute_lift > 0
                then 'Significant increase at alpha = 0.05'
            when {{ two_sided_p_value('s.cuped_z_statistic') }} < 0.05 and s.cuped_absolute_lift < 0
                then 'Significant decrease at alpha = 0.05'
            else 'No significant difference detected'
        end as interpretation
    from statistics as s
    left join health as h
        on s.experiment_key = h.experiment_key
)

select * from final
