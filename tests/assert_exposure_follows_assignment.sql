-- Exposure before assignment is chronologically impossible and indicates
-- clock skew or a join defect.
select
    experiment_key,
    user_id,
    assigned_at,
    exposed_at
from {{ ref('int_experiment_exposures') }}
where exposed_at < assigned_at
