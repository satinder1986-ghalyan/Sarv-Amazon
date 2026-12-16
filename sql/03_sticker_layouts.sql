-- 03  Sticker layouts (4x4 Studio designer)
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- AMAZON_LABEL_LAYOUTS_MIGRATION.sql  (2026-12-08)  —  barcode.html › 4x4 Studio › Design layouts
-- The sticker layouts (Slave and Master carton) are one JSON document in amz_config ('label_layouts'):
--   {rev, doc:{v, layouts:[{id,name,kind,w,h,els:[...]}], defaults, rules, inputs}}
-- Everyone with the app reads it; only the Admin saves. A save sends the rev it opened: a newer one = CONFLICT.
-- Every save is kept in amz_log (kind LAYOUT), the last 30, so an earlier version can be brought back.
-- Run after AMAZON_BARCODE_MIGRATION.sql. Nothing of that file is changed. Idempotent.

create or replace function public.amz_layout_check_(p jsonb)
returns text language plpgsql immutable set search_path to 'public' as $$
declare l jsonb; e jsonb; k text;
begin
  if p is null or coalesce(jsonb_typeof(p), '') <> 'object' or coalesce(jsonb_typeof(p->'layouts'), '') <> 'array' then return 'BAD_LAYOUT'; end if;
  if length(p::text) > 1500000 then return 'TOO_BIG'; end if;
  if jsonb_array_length(p->'layouts') not between 1 and 80 then return 'BAD_LAYOUT'; end if;
  for l in select * from jsonb_array_elements(p->'layouts') loop
    if coalesce(jsonb_typeof(l), '') <> 'object' or coalesce(l->>'id', '') = '' or btrim(coalesce(l->>'name', '')) = ''
       or coalesce(l->>'kind', '') not in ('slave', 'master') then return 'BAD_LAYOUT'; end if;
    if coalesce(jsonb_typeof(l->'w'), '') <> 'number' or coalesce(jsonb_typeof(l->'h'), '') <> 'number' then return 'BAD_LAYOUT'; end if;
    if (l->>'w')::numeric not between 10 and 200 or (l->>'h')::numeric not between 10 and 300 then return 'BAD_LAYOUT'; end if;
    if coalesce(jsonb_typeof(l->'els'), '') <> 'array' then return 'BAD_LAYOUT'; end if;
    if jsonb_array_length(l->'els') > 200 then return 'BAD_LAYOUT'; end if;
    for e in select * from jsonb_array_elements(l->'els') loop
      if coalesce(jsonb_typeof(e), '') <> 'object'
         or coalesce(e->>'type', '') not in ('text', 'barcode', 'qr', 'image', 'line', 'box', 'table', 'extras') then return 'BAD_LAYOUT'; end if;
      foreach k in array array['x', 'y', 'w', 'h'] loop
        if coalesce(jsonb_typeof(e->k), '') <> 'number' then return 'BAD_LAYOUT'; end if;
      end loop;
    end loop;
  end loop;
  return null;
end $$;
revoke all on function public.amz_layout_check_(jsonb) from public, anon, authenticated;

create or replace function public.amz_layouts_get(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); r public.amz_config;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  select * into r from public.amz_config where key = 'label_layouts';
  return jsonb_build_object('success', true, 'doc', r.value->'doc', 'rev', coalesce((r.value->>'rev')::int, 0), 'by', r.updated_by, 'at', r.updated_at);
end $$;

create or replace function public.amz_layouts_save(p_token text, p_doc jsonb, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); v_bad text; v_rev int; v jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  v_bad := public.amz_layout_check_(p_doc);
  if v_bad is not null then return jsonb_build_object('success', false, 'error', v_bad); end if;
  perform pg_advisory_xact_lock(hashtext('amz_label_layouts'));   -- two Admins saving at the same moment
  select coalesce((value->>'rev')::int, 0) into v_rev from public.amz_config where key = 'label_layouts';
  v_rev := coalesce(v_rev, 0);
  if coalesce(p_rev, 0) <> v_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'rev', v_rev); end if;
  v := jsonb_build_object('rev', v_rev + 1, 'doc', p_doc);
  insert into public.amz_config (key, value, updated_by) values ('label_layouts', v, c->>'name')
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  insert into public.amz_log (by_name, by_id, kind, key, action, after)
  values (c->>'name', c->>'uid', 'LAYOUT', 'label_layouts', case when v_rev = 0 then 'ADD' else 'EDIT' end, v);
  delete from public.amz_log where kind = 'LAYOUT'
     and id not in (select id from public.amz_log where kind = 'LAYOUT' order by id desc limit 30);
  return jsonb_build_object('success', true, 'rev', v_rev + 1);
end $$;

create or replace function public.amz_layouts_history(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token);
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  return jsonb_build_object('success', true, 'versions', coalesce((
    select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.at, 'by', l.by_name, 'rev', (l.after->>'rev')::int,
             'layouts', jsonb_array_length(l.after->'doc'->'layouts'),
             'names', (select string_agg(x->>'name', ', ') from jsonb_array_elements(l.after->'doc'->'layouts') x)) order by l.id desc)
      from public.amz_log l where l.kind = 'LAYOUT'), '[]'::jsonb));
end $$;

create or replace function public.amz_layouts_version(p_token text, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); v jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  select after->'doc' into v from public.amz_log where id = p_id and kind = 'LAYOUT';
  if v is null then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  return jsonb_build_object('success', true, 'doc', v);
end $$;

revoke all on function public.amz_layouts_get(text) from public;
revoke all on function public.amz_layouts_save(text, jsonb, int) from public;
revoke all on function public.amz_layouts_history(text) from public;
revoke all on function public.amz_layouts_version(text, bigint) from public;
grant execute on function public.amz_layouts_get(text) to anon, authenticated;
grant execute on function public.amz_layouts_save(text, jsonb, int) to anon, authenticated;
grant execute on function public.amz_layouts_history(text) to anon, authenticated;
grant execute on function public.amz_layouts_version(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
