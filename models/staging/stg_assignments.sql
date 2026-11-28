with source as (
    select * from {{ ref('raw_experiment_assignments') }}
),

cleaned as (
    select
        assignment_id,
        experiment_key,
        user_id,
        lower(trim(variant)) as variant,
        assigned_at
    from source
    where assigned_at between '{{ var("experiment_start") }}'
                         and '{{ var("experiment_end") }}'
)

select * from cleaned
