import os, csv, random, datetime as dt

random.seed(20260901)
ROOT = r"C:\Users\isaac\Documents\Claude Code\experiment-warehouse"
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

def write(name, rows, cols):
    path = os.path.join(SEEDS, name)
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols)
        w.writeheader()
        w.writerows(rows)
    print(name, len(rows), "rows")

write("raw_users.csv", users, ["user_id", "signup_date", "country", "plan_tier"])
write("raw_experiment_assignments.csv", assignments,
      ["assignment_id", "experiment_key", "user_id", "variant", "assigned_at"])
write("raw_events.csv", events,
      ["event_id", "user_id", "event_name", "event_at", "revenue_amount"])

# quick sanity readout so we know the seeds actually demonstrate what we claim
from collections import defaultdict
agg = defaultdict(lambda: defaultdict(lambda: [0, 0]))
exposed = set()
for e in events:
    if e["event_name"] == "experiment_viewed":
        exposed.add(e["user_id"])
conv = set(e["user_id"] for e in events if e["event_name"] == "purchase_completed")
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
