{#-
  Restaurant daypart from a LOCAL store timestamp. Stores open 10:30; drive-thru
  stores trade until 01:00, which still belongs to the previous business date.
-#}
{% macro daypart(local_ts) -%}
    case
        when to_time({{ local_ts }}) >= '22:00:00'::time
          or to_time({{ local_ts }}) <  '04:00:00'::time then 'LATE_NIGHT'
        when to_time({{ local_ts }}) <  '14:00:00'::time then 'LUNCH'
        when to_time({{ local_ts }}) <  '17:00:00'::time then 'AFTERNOON'
        when to_time({{ local_ts }}) <  '20:30:00'::time then 'DINNER'
        else 'EVENING'
    end
{%- endmacro %}
