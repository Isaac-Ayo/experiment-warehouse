with source as (
    select * from {{ ref('raw_events') }}
)

select
    event_id,
    user_id,
    lower(trim(event_name)) as event_name,
    event_at,
    coalesce(revenue_amount, 0) as revenue_amount
from source
