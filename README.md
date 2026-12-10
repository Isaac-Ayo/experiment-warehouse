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
                                                   └── fct_experiment_results
```

---

## The three decisions this project is actually about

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

---

## What's in it

| Model | Does |
|---|---|
| `stg_assignments` | Bucketing records, filtered to the analysis window, variant normalised |
| `stg_events` | Event stream, revenue defaulted to zero |
| `stg_users` | User registry |
| `int_experiment_exposures` | First exposure per user per experiment; drops assigned-but-never-exposed |
| `int_user_metrics` | One row per exposed user: converted, revenue, guardrail flag |
| `fct_experiment_health` | SRM chi-square and a plain-language readout verdict |
| `fct_experiment_results` | Lift, z, two-sided p, 95% CI, interpretation, per metric |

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

Three singular tests encode things that should be impossible:

- `assert_one_assignment_per_user_per_experiment` — a double-bucketed user means
  the assignment service isn't deterministic, which invalidates everything downstream
- `assert_exposure_follows_assignment` — exposure before assignment is
  chronologically impossible and indicates clock skew or a join defect
- `assert_confidence_interval_contains_point_estimate` — arithmetic sanity on the
  interval construction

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

That is the command CI runs. It builds 3 seeds, 3 views and 2 tables and passes
28 data tests in about three seconds, and it reproduces every number in the table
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

---

## What this is not

It's a focused demonstration, not a platform. Honest about its edges:

- **Fixed-horizon frequentist only.** No sequential testing, so peeking at interim
  results inflates the false-positive rate. Real deployments want either a fixed
  sample size agreed in advance or a sequential method that tolerates peeking.
- **No multiple-comparison correction.** Reading many metrics at alpha = 0.05
  means some will be "significant" by chance. The guardrail framing partly covers
  for this; a Benjamini-Hochberg step would cover it properly.
- **No variance reduction.** CUPED would meaningfully tighten the intervals here.
- **Binary metrics only** for the z test. Revenue is carried through to
  `int_user_metrics` but not tested, because revenue distributions are heavily
  skewed and a t-test on raw revenue is usually the wrong tool.
