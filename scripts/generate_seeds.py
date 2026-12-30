import os, csv, random, datetime as dt

random.seed(20260901)
# Repo-relative, so anyone can regenerate the committed seeds and diff them.
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SEEDS = os.path.join(ROOT, "seeds")
os.makedirs(SEEDS, exist_ok=True)

START = dt.datetime(2026, 9, 1, 8, 0, 0)
COUNTRIES = ["CA", "US", "GB", "AU", "DE"]
TIERS = ["free", "starter", "pro"]

# experiment_key -> (n_users, control_share, control_conv, treatment_conv,
#                    control_ticket, treatment_ticket, exposure_rate)
EXPERIMENTS = {
    # healthy, real effect
    "checkout_redesign_v2":  (4200, 0.500, 0.1100, 0.1290, 0.0320, 0.0365, 0.86),
    # SRM broken on purpose -- the health model must catch this
    "onboarding_tooltip":    (3600, 0.551, 0.0840, 0.0905, 0.0210, 0.0205, 0.88),
    # healthy, genuine null -- the pipeline should decline to call a winner
    "pricing_page_copy":     (3800, 0.500, 0.1050, 0.1082, 0.0245, 0.0251, 0.84),
}

# CUPED covariate. Purchases in the 28 days BEFORE assignment, drawn from a
# Poisson whose mean depends on whether the user went on to convert, which is
# what makes the covariate correlated with the metric and therefore useful.
#
# Be clear about what this is: in a real experiment the covariate is measured
# before randomisation and is independent of the variant by construction. Here
# the in-experiment outcomes were already fixed by the loop below, so the only
# way to manufacture a correlated covariate is to condition on the realised
# outcome. That induces a small, incidental imbalance between the arms, which
# is exactly why fct_experiment_results_cuped checks covariate balance and
# refuses the adjusted readout when the imbalance exceeds chance.
#
# These two numbers set the correlation, and therefore the size of the
# variance reduction. They were chosen before looking at any result.
PRE_PERIOD_DAYS = 28
PRE_LAMBDA_NON_CONVERTER = 0.12
PRE_LAMBDA_CONVERTER = 0.60

users, assignments, events = [], [], []
uid_n = 0
aid_n = 0
eid_n = 0

def ts(offset_minutes):
    return (START + dt.timedelta(minutes=offset_minutes)).strftime("%Y-%m-%d %H:%M:%S")

for exp, (n, ctl_share, c_conv, t_conv, c_tkt, t_tkt, exp_rate) in EXPERIMENTS.items():
    for _ in range(n):
        uid_n += 1
        uid = "u_%06d" % uid_n
        signup_offset = random.randint(-400, -1)
        users.append({
            "user_id": uid,
            "signup_date": (START + dt.timedelta(days=signup_offset)).strftime("%Y-%m-%d"),
            "country": random.choice(COUNTRIES),
            "plan_tier": random.choice(TIERS),
        })

        variant = "control" if random.random() < ctl_share else "treatment"
        assign_min = random.randint(0, 60 * 24 * 40)
        aid_n += 1
        assignments.append({
            "assignment_id": "a_%06d" % aid_n,
            "experiment_key": exp,
            "user_id": uid,
            "variant": variant,
            "assigned_at": ts(assign_min),
        })

        # Not every assigned user is exposed. This is the point of the
        # exposure model -- assignment is not exposure.
        if random.random() > exp_rate:
            continue

        expose_min = assign_min + random.randint(1, 240)
        eid_n += 1
        events.append({
            "event_id": "e_%07d" % eid_n,
            "user_id": uid,
            "event_name": "experiment_viewed",
            "event_at": ts(expose_min),
            "revenue_amount": "",
        })

        conv_p = c_conv if variant == "control" else t_conv
        if random.random() < conv_p:
            eid_n += 1
            events.append({
                "event_id": "e_%07d" % eid_n,
                "user_id": uid,
                "event_name": "purchase_completed",
                "event_at": ts(expose_min + random.randint(2, 2880)),
                "revenue_amount": "%.2f" % round(random.lognormvariate(4.0, 0.55), 2),
            })

        tkt_p = c_tkt if variant == "control" else t_tkt
        if random.random() < tkt_p:
            eid_n += 1
            events.append({
                "event_id": "e_%07d" % eid_n,
                "user_id": uid,
                "event_name": "support_ticket_created",
                "event_at": ts(expose_min + random.randint(10, 4320)),
                "revenue_amount": "",
            })

# Everything above this line is the original event stream. Freezing the count
# here keeps the pre-period rows strictly appended, so every row that was in
# the committed seeds before CUPED is still byte-for-byte where it was, and
# every existing readout is unchanged.
n_experiment_events = len(events)

converted_users = set(
    e["user_id"] for e in events[:n_experiment_events]
    if e["event_name"] == "purchase_completed"
)
signup_by_user = {u["user_id"]: u["signup_date"] for u in users}

# A separate stream, so adding the covariate cannot perturb anything above.
pre_rng = random.Random(451)

def poisson(rng, lam):
    """Knuth. Fine at these tiny rates and keeps the script dependency-free."""
    limit, k, p = pow(2.718281828459045, -lam), 0, 1.0
    while True:
        p *= rng.random()
        if p <= limit:
            return k
        k += 1

for a in assignments:
    assigned_at = dt.datetime.strptime(a["assigned_at"], "%Y-%m-%d %H:%M:%S")
    window_start = assigned_at - dt.timedelta(days=PRE_PERIOD_DAYS)
    signup = dt.datetime.strptime(signup_by_user[a["user_id"]], "%Y-%m-%d")
    if signup > window_start:
        window_start = signup
    window_minutes = int((assigned_at - window_start).total_seconds() // 60)
    if window_minutes <= 1:
        continue

    lam = (PRE_LAMBDA_CONVERTER if a["user_id"] in converted_users
           else PRE_LAMBDA_NON_CONVERTER)
    for _ in range(poisson(pre_rng, lam)):
        eid_n += 1
        at = window_start + dt.timedelta(minutes=pre_rng.randint(1, window_minutes - 1))
        events.append({
            "event_id": "e_%07d" % eid_n,
            "user_id": a["user_id"],
            "event_name": "purchase_completed",
            "event_at": at.strftime("%Y-%m-%d %H:%M:%S"),
            "revenue_amount": "%.2f" % round(pre_rng.lognormvariate(4.0, 0.55), 2),
        })

def write(name, rows, cols):
    path = os.path.join(SEEDS, name)
    # Explicit LF: the committed seeds are LF, so this reproduces them
    # byte-for-byte on any platform rather than only on Windows.
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols, lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    print(name, len(rows), "rows")

write("raw_users.csv", users, ["user_id", "signup_date", "country", "plan_tier"])
write("raw_experiment_assignments.csv", assignments,
      ["assignment_id", "experiment_key", "user_id", "variant", "assigned_at"])
write("raw_events.csv", events,
      ["event_id", "user_id", "event_name", "event_at", "revenue_amount"])
print("  of which pre-period purchases:", len(events) - n_experiment_events)

# quick sanity readout so we know the seeds actually demonstrate what we claim.
# Scoped to the experiment-period events only -- a pre-period purchase is not
# a conversion and must never be counted as one.
from collections import defaultdict
agg = defaultdict(lambda: defaultdict(lambda: [0, 0]))
exposed = set()
for e in events[:n_experiment_events]:
    if e["event_name"] == "experiment_viewed":
        exposed.add(e["user_id"])
conv = set(e["user_id"] for e in events[:n_experiment_events]
           if e["event_name"] == "purchase_completed")
pre_count = defaultdict(int)
for e in events[n_experiment_events:]:
    pre_count[e["user_id"]] += 1

for a in assignments:
    if a["user_id"] not in exposed:
        continue
    cell = agg[a["experiment_key"]][a["variant"]]
    cell[0] += 1
    if a["user_id"] in conv:
        cell[1] += 1

print()
for exp in EXPERIMENTS:
    c = agg[exp]["control"]; t = agg[exp]["treatment"]
    n = c[0] + t[0]
    chi = ((c[0] - n / 2.0) ** 2) / (n / 2.0) + ((t[0] - n / 2.0) ** 2) / (n / 2.0)
    print("%-22s control %d/%d=%.4f  treatment %d/%d=%.4f  chi2=%.2f %s" % (
        exp, c[1], c[0], c[1] / c[0], t[1], t[0], t[1] / t[0], chi,
        "<-- SRM FLAGGED" if chi > 10.828 else ""))

# Correlation between the covariate and the metric, over exposed users.
# This is the quantity CUPED's variance reduction is a function of.
print()
for exp in EXPERIMENTS:
    xs, ys = [], []
    for a in assignments:
        if a["experiment_key"] != exp or a["user_id"] not in exposed:
            continue
        xs.append(pre_count[a["user_id"]])
        ys.append(1 if a["user_id"] in conv else 0)
    n = len(xs)
    mx, my = sum(xs) / n, sum(ys) / n
    cov = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / n
    vx = sum((x - mx) ** 2 for x in xs) / n
    vy = sum((y - my) ** 2 for y in ys) / n
    r = cov / ((vx * vy) ** 0.5)
    print("%-22s corr(pre_purchases, converted)=%.4f  implied variance reduction=%.1f%%" % (
        exp, r, 100 * r * r))
