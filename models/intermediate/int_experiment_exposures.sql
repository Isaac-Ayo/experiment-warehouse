{#
    The single most common way an experiment readout goes wrong is counting
    assignment as exposure. A user bucketed into a variant who never reached
    the surface under test tells you nothing, and including them dilutes the
    effect toward zero.

    This model resolves each user to their FIRST exposure per experiment, and
    everything downstream is measured from that moment forward.
#}

with assignments as (
    select * from {{ ref('stg_assignments') }}
),

exposure_events as (
    select
        user_id,
        event_at
    from {{ ref('stg_events') }}
    where event_name = 'experiment_viewed'
),

first_exposure as (
    select
        a.experiment_key,
        a.user_id,
        a.variant,
        a.assigned_at,
        min(e.event_at) as exposed_at
    from assignments as a
    inner join exposure_events as e
        on a.user_id = e.user_id
        -- exposure must follow assignment, never precede it
        and e.event_at >= a.assigned_at
    group by 1, 2, 3, 4
)

select
    experiment_key,
    user_id,
    variant,
    assigned_at,
    exposed_at
from first_exposure
