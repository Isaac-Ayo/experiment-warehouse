{#
    Two-sided p-value for a z statistic.

    Snowflake has no built-in normal CDF, so this implements the
    Abramowitz & Stegun 7.1.26 rational approximation of erf(x),
    which is accurate to about 1.5e-7 across the whole real line.
    That is far tighter than any experiment decision needs.

        erf(x) ~= 1 - (a1*t + a2*t^2 + a3*t^3 + a4*t^4 + a5*t^5) * exp(-x^2)
        where t = 1 / (1 + p*x),  p = 0.3275911,  x >= 0

    Then:
        Phi(z)      = 0.5 * (1 + erf(z / sqrt(2)))
        two-sided p = 2 * (1 - Phi(|z|))
#}

{% macro erf(x) %}
    (
        sign({{ x }}) * (
            1 - (
                  0.254829592  * (1 / (1 + 0.3275911 * abs({{ x }})))
                - 0.284496736  * power(1 / (1 + 0.3275911 * abs({{ x }})), 2)
                + 1.421413741  * power(1 / (1 + 0.3275911 * abs({{ x }})), 3)
                - 1.453152027  * power(1 / (1 + 0.3275911 * abs({{ x }})), 4)
                + 1.061405429  * power(1 / (1 + 0.3275911 * abs({{ x }})), 5)
            ) * exp(-power(abs({{ x }}), 2))
        )
    )
{% endmacro %}


{% macro two_sided_p_value(z) %}
    {#- p = 2 * (1 - Phi(|z|)) = 1 - erf(|z| / sqrt(2)) -#}
    greatest(
        0.0,
        least(1.0, 1 - {{ erf("abs(" ~ z ~ ") / sqrt(2)") }})
    )
{% endmacro %}


{% macro pooled_z_statistic(conv_a, n_a, conv_b, n_b) %}
    {#-
        Two-proportion z test with a pooled standard error.
        Pooled is the correct choice when testing H0: p_a = p_b, because
        under the null the two groups share one underlying rate.
    -#}
    (
        case
            when {{ n_a }} = 0 or {{ n_b }} = 0 then null
            when (({{ conv_a }} + {{ conv_b }}) / nullif({{ n_a }} + {{ n_b }}, 0)) in (0, 1) then null
            else
                (({{ conv_b }} / nullif({{ n_b }}, 0)) - ({{ conv_a }} / nullif({{ n_a }}, 0)))
                / nullif(
                    sqrt(
                        (({{ conv_a }} + {{ conv_b }}) / nullif({{ n_a }} + {{ n_b }}, 0))
                        * (1 - (({{ conv_a }} + {{ conv_b }}) / nullif({{ n_a }} + {{ n_b }}, 0)))
                        * ((1.0 / nullif({{ n_a }}, 0)) + (1.0 / nullif({{ n_b }}, 0)))
                    ), 0
                )
        end
    )
{% endmacro %}
