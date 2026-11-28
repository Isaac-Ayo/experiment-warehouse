{#
    Default dbt behaviour concatenates the target schema and the custom
    schema, which produces DBT_CI_MARTS in CI and DBT_DEV_MARTS locally.
    That is what we want, so this only strips the prefix for production
    where the schema names should be clean: MARTS, not PROD_MARTS.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}
        {{ default_schema }}
    {%- elif target.name == 'prod' -%}
        {{ custom_schema_name | trim }}
    {%- else -%}
        {{ default_schema }}_{{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
