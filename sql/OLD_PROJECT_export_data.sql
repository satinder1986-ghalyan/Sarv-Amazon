-- DATA COPY. Ye file PURANE (Sarv ERP) Supabase project ke SQL Editor me chalayein. Ye sirf PADHTI hai.
-- Result me EK hi cell aayega (COPY_THIS_CELL): us cell par click karke Ctrl+C, phir NAYE project ke SQL Editor me
-- paste karke Run karein (01 se 06 chalane ke BAAD). Naye project me jo pehle se hai wo nahi badalta.
select 'begin;' || E'\n' || coalesce(string_agg(stmt, E'\n' order by ord, k), '-- no data') || E'\ncommit;' as "COPY_THIS_CELL"
from (
  select 1 as ord, t.parent_sku as k, format('insert into public.amz_parents select * from jsonb_populate_record(null::public.amz_parents, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_parents t
  union all
  select 2 as ord, t.sku as k, format('insert into public.amz_slaves select * from jsonb_populate_record(null::public.amz_slaves, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_slaves t
  union all
  select 3 as ord, t.id::text as k, format('insert into public.amz_orders select * from jsonb_populate_record(null::public.amz_orders, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_orders t
  union all
  select 4 as ord, t.key as k, format('insert into public.amz_config select * from jsonb_populate_record(null::public.amz_config, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_config t
  union all
  select 5 as ord, t.code as k, format('insert into public.amz_ship_to select * from jsonb_populate_record(null::public.amz_ship_to, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_ship_to t
  union all
  select 6 as ord, t.name as k, format('insert into public.amz_counter select * from jsonb_populate_record(null::public.amz_counter, %L::jsonb) on conflict do nothing;', to_jsonb(t)::text) as stmt from public.amz_counter t
  union all
  select 7 as ord, t.id::text as k, format('insert into public.truck_loads select * from jsonb_populate_record(null::public.truck_loads, %L::jsonb) on conflict do nothing;', (to_jsonb(t) || jsonb_build_object('owner_uid', '00000000-0000-0000-0000-000000000001', 'owner_name', 'ADMIN'))::text) as stmt from public.truck_loads t
) x;
