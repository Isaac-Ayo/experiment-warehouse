-- A user bucketed twice into the same experiment means the assignment
-- service is not deterministic, which invalidates every downstream number.
select
    experiment_key,
    user_id,
    count(*) as assignment_count
from {{ ref('stg_assignments') }}
group by 1, 2
having count(*) > 1
