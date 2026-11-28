{#
    Called by CI teardown. Snowflake charges for storage, so an abandoned
    schema per pull request is a real, if small, recurring cost.
#}
{% macro drop_ci_schema(schema) %}
    {% set sql %}
        drop schema if exists {{ target.database }}.{{ schema }} cascade
    {% endset %}
    {% do run_query(sql) %}
    {% do log("Dropped schema " ~ schema, info=True) %}
{% endmacro %}
