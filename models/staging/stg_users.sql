with source as (
    select * from {{ ref('raw_users') }}
)

select
    user_id,
    signup_date,
    country,
    plan_tier
from source
