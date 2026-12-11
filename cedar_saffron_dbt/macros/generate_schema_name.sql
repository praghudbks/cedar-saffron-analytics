{#-
  Schema routing.

  dbt's default behaviour CONCATENATES the target schema and a model's custom
  schema (+schema: marts with target schema MARTS would build MARTS_MARTS).

  This override uses dbt's built-in generate_schema_name_for_env:
    * target 'prod'  -> custom schema as-is (STAGING, INTERMEDIATE, MARTS)
    * any other target (dev, ci) -> everything in the target's own schema
      (DEV or CI), so developers and pull requests never touch prod.
-#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {{ generate_schema_name_for_env(custom_schema_name, node) }}
{%- endmacro %}
