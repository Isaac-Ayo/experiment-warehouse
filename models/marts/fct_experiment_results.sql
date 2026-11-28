{#
    Per-experiment, per-metric readout against control.

    Reports absolute lift, relative lift, a two-proportion z statistic with a
    pooled standard error, a two-sided p-value and a 95% confidence interval
    on the absolute difference.

    The CI uses the UNPOOLED standard error, which is correct for interval
    estimation -- pooling is a null-hypothesis device and does not belong in
    an interval around an observed difference. Mixing the two is a common
    and quiet error.

    is_readable is carried through from the SRM check so nobody reads a
    number from a broken experiment.
#}

with user_metrics as (
    select * from {{ ref('int_user_metrics') }}
),

health as (
    select
        experiment_key,
        has_sample_ratio_mismatch
    from {{ ref('fct_experiment_health') }}
),

unpivoted as (
    select experiment_key, variant, user_id, 'conversion'     as metric_name, converted             as metric_value from user_metrics
    union all
    select experiment_key, variant, user_id, 'support_ticket' as metric_name, raised_support_ticket as metric_value from user_metrics
),

aggregated as (
    select
        experiment_key,
        metric_name,
        variant,
        count(*)          as n_users,
        sum(metric_value) as n_converted
    from unpivoted
    group by 1, 2, 3
),

paired as (
    select
        c.experiment_key,
        c.metric_name,
        c.n_users      as control_n,
        c.n_converted  as control_converted,
        t.n_users      as treatment_n,
        t.n_converted  as treatment_converted
    from aggregated as c
    inner join aggregated as t
        on c.experiment_key = t.experiment_key
        and c.metric_name = t.metric_name
        and t.variant = 'treatment'
    where c.variant = 'control'
),

rates as (
    select
        *,
        control_converted   / nullif(control_n, 0)   as control_rate,
        treatment_converted / nullif(treatment_n, 0) as treatment_rate
    from paired
),

statistics as (
    select
        *,
        treatment_rate - control_rate as absolute_lift,
        (treatment_rate - control_rate) / nullif(control_rate, 0) as relative_lift,

        {{ pooled_z_statistic('control_converted', 'control_n',
                              'treatment_converted', 'treatment_n') }} as z_statistic,

        -- unpooled SE, for the confidence interval only
        sqrt(
              (control_rate   * (1 - control_rate))   / nullif(control_n, 0)
            + (treatment_rate * (1 - treatment_rate)) / nullif(treatment_n, 0)
        ) as se_unpooled
    from rates
),

final as (
    select
        s.experiment_key,
        s.metric_name,
        s.control_n,
        s.treatment_n,
        round(s.control_rate, 5)    as control_rate,
        round(s.treatment_rate, 5)  as treatment_rate,
        round(s.absolute_lift, 5)   as absolute_lift,
        round(s.relative_lift, 5)   as relative_lift,
        round(s.z_statistic, 4)     as z_statistic,
        round({{ two_sided_p_value('s.z_statistic') }}, 5) as p_value,
        round(s.absolute_lift - 1.959964 * s.se_unpooled, 5) as ci_95_lower,
        round(s.absolute_lift + 1.959964 * s.se_unpooled, 5) as ci_95_upper,

        not h.has_sample_ratio_mismatch as is_readable,

        case
            when h.has_sample_ratio_mismatch
                then 'BLOCKED - sample ratio mismatch'
            when {{ two_sided_p_value('s.z_statistic') }} < 0.05 and s.absolute_lift > 0
                then 'Significant increase at alpha = 0.05'
            when {{ two_sided_p_value('s.z_statistic') }} < 0.05 and s.absolute_lift < 0
                then 'Significant decrease at alpha = 0.05'
            else 'No significant difference detected'
        end as interpretation
    from statistics as s
    left join health as h
        on s.experiment_key = h.experiment_key
)

select * from final
