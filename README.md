# experiment-warehouse

A dbt project on Snowflake that turns a raw event stream into experiment readouts
you can defend in a product review — with the checks that stop you reading a
result you shouldn't.

Built because most A/B pipelines compute a p-value and stop there. The hard part
was never the arithmetic. It's knowing when the number in front of you is
meaningless, and refusing to publish it.

```
seeds (synthetic)  →  staging  →  intermediate  →  marts
                                                   ├── fct_experiment_health   ← read this first
                                                   ├── fct_experiment_results
                                                   └── fct_experiment_results_cuped
```

---

## The four decisions this project is actually about

### 1. Assignment is not exposure

A user bucketed into a variant who never reached the surface under test tells you
nothing. Include them and you dilute the effect toward zero — the more of them
there are, the more every experiment looks like a null result.

`int_experiment_exposures` resolves each user to their **first** exposure event
per experiment, and every metric downstream is measured strictly from that
timestamp forward. The seeded data deliberately exposes only ~85% of assigned
users so the gap is visible in the output rather than theoretical.

### 2. Check the split before you read the result

Sample Ratio Mismatch is the check that separates people who have run experiments
from people who have read about them. If a 50/50 design returns 55/45 on a large
sample, something upstream is broken — a redirect dropping users, a bot filter
applied unevenly, an SDK failing on one branch — and **the treatment effect is
unreadable no matter how good the p-value looks**.

`fct_experiment_health` runs a chi-square test (1 d.f., alarm at p < 0.001,
critical value 10.828) and `fct_experiment_results` carries an `is_readable`
flag through from it. A flagged experiment returns
`BLOCKED - sample ratio mismatch` in place of an interpretation.

One of the three seeded experiments is deliberately broken this way, so the check
has something to catch on a clean clone.

### 3. Pooled and unpooled standard errors are not interchangeable

The z statistic uses a **pooled** standard error, which is correct when testing
`H0: p_control = p_treatment` — under the null the groups share one underlying rate.

The 95% confidence interval uses the **unpooled** standard error, which is correct
for interval estimation, because an interval is built around an observed
difference rather than a hypothesised equality.

Using one for both is a common and quiet error. It doesn't throw, it just gives
you a slightly wrong interval that nobody checks.

### 4. Remove the variance you can explain, then check you were allowed to

Most of the variation in whether a user converts has nothing to do with the
treatment — it's just who the user already was. Measure that from before
randomisation and you can subtract it, which shrinks the interval without
touching the estimate. That's CUPED:

```
y_cuped = y - theta * (x - mean(x))        theta = cov(y, x) / var(x)
```

`fct_experiment_results_cuped` reports the adjusted result **next to** the
unadjusted one, never instead of it. Two choices inside it are the point:

**theta is fitted once per experiment across both arms.** Fit it per arm and the
adjustment starts absorbing the treatment effect itself.

**The covariate gets its own balance check.** CUPED is only valid when the
pre-period covariate is balanced across arms — which randomisation should give
you for free, since `x` predates assignment. When it isn't balanced, the
adjustment moves the estimate for a reason that has nothing to do with the
treatment. So the model computes `covariate_balance_z` and blocks the adjusted
readout past the same p < 0.001 bar the SRM check uses. Same discipline, one
layer down.

---

## What's in it

| Model | Does |
|---|---|
| `stg_assignments` | Bucketing records, filtered to the analysis window, variant normalised |
| `stg_events` | Event stream, revenue defaulted to zero |
| `stg_users` | User registry |
| `int_experiment_exposures` | First exposure per user per experiment; drops assigned-but-never-exposed |
| `int_user_metrics` | One row per exposed user: converted, revenue, guardrail flag, pre-period covariate |
| `fct_experiment_health` | SRM chi-square and a plain-language readout verdict |
| `fct_experiment_results` | Lift, z, two-sided p, 95% CI, interpretation, per metric |
| `fct_experiment_results_cuped` | CUPED-adjusted conversion beside the unadjusted result, with variance reduction and a covariate balance check |

**Guardrail metrics are first-class.** `support_ticket_created` is reported
alongside conversion, because a treatment that lifts conversion while driving
support load is not a win — it's a cost transfer, and it should appear on the
same screen as the metric someone wants to celebrate.

### Snowflake has no normal CDF

So `macros/normal_cdf.sql` implements the Abramowitz & Stegun 7.1.26 rational
approximation of `erf(x)`, accurate to about 1.5e-7 — far tighter than any
experiment decision requires. The p-value falls out of it:

```
Phi(z)      = 0.5 * (1 + erf(z / sqrt(2)))
two-sided p = 2 * (1 - Phi(|z|))
```

---

## Tests

Schema tests cover uniqueness, nullability, accepted values and range bounds
(rates and p-values constrained to [0,1]).

Six singular tests encode things that should be impossible:

- `assert_one_assignment_per_user_per_experiment` — a double-bucketed user means
  the assignment service isn't deterministic, which invalidates everything downstream
- `assert_exposure_follows_assignment` — exposure before assignment is
  chronologically impossible and indicates clock skew or a join defect
- `assert_confidence_interval_contains_point_estimate` — arithmetic sanity on the
  interval construction
- `assert_cuped_unadjusted_matches_results` — the unadjusted side of the CUPED
  table must be the same readout as `fct_experiment_results`. If they drift
  apart, the variance reduction is being measured against the wrong baseline
  while still looking precise
- `assert_cuped_variance_reduction_matches_correlation` — checks the model
  against the theory it claims to implement: variance should fall by about
  `corr(x, y)²`. This is the one that catches a sign error in `theta`, which
  otherwise produces entirely plausible-looking numbers
- `assert_cuped_covariate_precedes_assignment` — a user's pre-period purchases
  plus their post-exposure purchases can never exceed the purchases they made.
  If the two windows ever overlap, the same event is counted twice and the sum
  goes over the total

The CUPED tests were verified by mutation: flipping the sign of `theta` in the
adjustment makes two of them fail, so they are checking something rather than
passing by construction.

---

## CI

`.github/workflows/ci.yml` runs in two stages.

**Every push and pull request** builds every model and runs every test against
**DuckDB**. The seeds are committed and the project uses no Snowflake-specific
SQL, so this needs no account, no credentials and no secrets — a fork gets a
green build immediately.

**When Snowflake credentials are configured**, a second job repeats the build
against Snowflake. Each PR builds into **its own schema** (`DBT_CI_PR_<number>`)
so concurrent runs can't collide, and a teardown step drops it afterwards —
abandoned CI schemas are a small but real recurring storage cost. Without those
secrets the job is **skipped rather than failed**, because a red build that only
means "no warehouse attached" trains you to ignore red builds.

Optional repository secrets for the Snowflake stage:

```
SNOWFLAKE_ACCOUNT  SNOWFLAKE_USER  SNOWFLAKE_PASSWORD
SNOWFLAKE_ROLE     SNOWFLAKE_WAREHOUSE  SNOWFLAKE_DATABASE
```

---

## Running it

No warehouse required. The project uses no Snowflake-specific SQL, so the whole
thing — seeds, models, tests — runs on DuckDB from a clean clone:

```bash
pip install -r requirements.txt
cp profiles.yml.example profiles.yml
dbt deps
dbt build --target duckdb
```

That is the command CI runs. It builds 3 seeds, 3 views and 3 tables and passes
40 data tests in about three seconds, and it reproduces every number in the tables
below exactly.

Against a real warehouse, point the `dev` target at Snowflake instead:

```bash
cp profiles.yml.example ~/.dbt/profiles.yml   # then fill in
dbt build
```

Seeds are synthetic and committed, so nothing here depends on access to anything.
Regenerate them with `python scripts/generate_seeds.py` — the random seed is fixed.

### What the seeded data demonstrates

| Experiment | Control | Treatment | Outcome |
|---|---|---|---|
| `checkout_redesign_v2` | 9.65% | 12.10% | Significant increase, split healthy |
| `onboarding_tooltip` | — | — | **Blocked — SRM, chi-square 13.7** |
| `pricing_page_copy` | 10.64% | 9.68% | No significant difference |

The third case matters as much as the first. A pipeline that only ever produces
winners isn't measuring anything.

### What CUPED does to those readouts

| Experiment | Unadjusted lift (95% CI) | CUPED lift (95% CI) | Variance removed |
|---|---|---|---|
| `checkout_redesign_v2` | +0.0245 (0.0042, 0.0448), p = 0.018 | +0.0239 (0.0049, 0.0428), p = 0.013 | 13.0% |
| `onboarding_tooltip` | blocked — SRM | blocked — SRM | 6.3% |
| `pricing_page_copy` | −0.0096 (−0.0306, 0.0114), p = 0.369 | −0.0044 (−0.0243, 0.0155), p = 0.664 | 10.4% |

The estimate barely moves and the interval tightens — which is exactly what
variance reduction is supposed to look like. It does not manufacture a result:
`pricing_page_copy` is still a null, and `onboarding_tooltip` is still blocked.

**Read the 13.0% as a property of this generator, not of anything real.** The
seeds had no pre-experiment data, so `scripts/generate_seeds.py` now writes
purchase history in the 28 days before each user's assignment, drawn from a
separate random stream and appended, leaving every pre-existing row and every
existing readout byte-for-byte unchanged. The correlation between that covariate
and conversion — and therefore the size of the variance reduction — is set by two
constants at the top of the generator, fixed before looking at any result. On
real data the number would be whatever it would be. What the figures here
demonstrate is that the arithmetic is right, not that CUPED buys you 13%.

One honest wrinkle, stated because it would otherwise be invisible: in a real
experiment the covariate is measured before randomisation and is independent of
the variant by construction. Here the outcomes were already fixed, so the only
way to manufacture a correlated covariate was to condition on the realised
outcome, which induces a small incidental imbalance between arms. That is
precisely why `covariate_balance_z` exists and why the model blocks on it.

---

## What this is not

It's a focused demonstration, not a platform. Honest about its edges:

- **Fixed-horizon frequentist only.** No sequential testing, so peeking at interim
  results inflates the false-positive rate. Real deployments want either a fixed
  sample size agreed in advance or a sequential method that tolerates peeking.
- **No multiple-comparison correction.** Reading many metrics at alpha = 0.05
  means some will be "significant" by chance. The guardrail framing partly covers
  for this; a Benjamini-Hochberg step would cover it properly.
- **Binary metrics only** for the z test. Revenue is carried through to
  `int_user_metrics` but not tested, because revenue distributions are heavily
  skewed and a t-test on raw revenue is usually the wrong tool.
