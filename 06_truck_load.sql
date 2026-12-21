-- 06  Truck Load ke saved plans
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- TRUCK_LOAD_MIGRATION.sql  (2026-12-07, safe to run more than once)
-- Truck Load Pro (Truck-load.html, opened from the barcode app's bottom nav): a dispatch load
-- calculator. Until now every saved plan lived only in ONE browser's localStorage
-- (truck_load_pro_history_v1). This keeps them on the server so they open on any device.
--   * PRIVATE: every row belongs to one user (owner_uid = the session's user). Nobody else reads it
--     through these functions (like My Notepad). RLS is on with NO policies, so the anon key cannot
--     read the table directly; all access is through the token-checked tl_* RPCs below.
--   * ONE table with the whole plan in a jsonb `data`, plus a few columns pulled out for the list
--     (po_ref / verdict / space_pct / qty / total_wt), so a new field in the page needs no migration.
--   * The page makes the id (a uuid), so a plan saved offline keeps its id when it reaches the server
--     (an upsert on the id, never a duplicate).
--   * Delete = soft delete (deleted_at); the page keeps localStorage as its offline cache.
-- Function names: writes carry save / delete, so offline-sync.js never replays them from its cache.

create table if not exists public.truck_loads (
  id          uuid primary key,
  owner_uid   uuid not null,
  owner_name  text not null default '',
  po_ref      text not null default '',
  truck_name  text not null default '',
  verdict     text not null default '',
  space_pct   numeric not null default 0,
  qty         integer not null default 0,
  total_wt    numeric not null default 0,
  data        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);
create index if not exists truck_loads_owner_upd on public.truck_loads (owner_uid, updated_at desc);
alter table public.truck_loads enable row level security;

-- Session -> user. Same rule as the other token checks (revoked / expired / inactive refused).
create or replace function public.tl_ctx_(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare v_uid uuid; v_u record;
begin
  if coalesce(p_token, '') = '' then return jsonb_build_object('ok', false, 'error', 'NO_TOKEN'); end if;
  select s.user_id into v_uid from public.app_sessions s
   where s.token = p_token and coalesce(s.revoked, false) = false and (s.expires_at is null or s.expires_at > now());
  if v_uid is null then return jsonb_build_object('ok', false, 'error', 'NO_SESSION'); end if;
  select u.id, u.user_name, coalesce(u.is_active, true) as active into v_u from public.app_users u where u.id = v_uid;
  if v_u.id is null then return jsonb_build_object('ok', false, 'error', 'NO_SESSION'); end if;
  if not v_u.active then return jsonb_build_object('ok', false, 'error', 'USER_INACTIVE'); end if;
  return jsonb_build_object('ok', true, 'uid', v_uid, 'name', coalesce(v_u.user_name, ''));
end $function$;

-- One row as the page reads it (the whole plan is in `data`).
create or replace function public.tl_row_(r public.truck_loads)
returns jsonb language sql stable as $function$
  select jsonb_build_object('id', r.id, 'ownerName', r.owner_name, 'poRef', r.po_ref, 'truckName', r.truck_name,
    'verdict', r.verdict, 'spacePct', r.space_pct, 'qty', r.qty, 'totalWt', r.total_wt, 'data', r.data,
    'createdAt', r.created_at, 'updatedAt', r.updated_at, 'deletedAt', r.deleted_at)
$function$;

-- Create or update one plan (upsert on the page-made id). p_row = {id, poRef, truckName, verdict,
-- spacePct, qty, totalWt, data:{...the whole calculator state...}}.
create or replace function public.tl_save(p_token text, p_row jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare
  c jsonb := public.tl_ctx_(p_token); v_uid uuid; v_id uuid; v_old public.truck_loads; v_new public.truck_loads;
  v_data jsonb := coalesce(p_row->'data', '{}'::jsonb);
begin
  if not (c->>'ok')::boolean then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  v_uid := (c->>'uid')::uuid;
  begin v_id := (p_row->>'id')::uuid; exception when others then v_id := null; end;
  if v_id is null or jsonb_typeof(v_data) <> 'object' then return jsonb_build_object('success', false, 'error', 'BAD_DATA'); end if;
  if octet_length(v_data::text) > 1000000 then return jsonb_build_object('success', false, 'error', 'TOO_BIG'); end if;
  perform pg_advisory_xact_lock(hashtext('tl:' || v_id::text));
  select * into v_old from public.truck_loads where id = v_id;
  if v_old.id is not null and v_old.owner_uid <> v_uid then
    return jsonb_build_object('success', false, 'error', 'NOT_FOUND');          -- someone else's id: never overwritten
  end if;
  if v_old.id is null then
    insert into public.truck_loads (id, owner_uid, owner_name, po_ref, truck_name, verdict, space_pct, qty, total_wt, data)
    values (v_id, v_uid, c->>'name',
            left(coalesce(p_row->>'poRef', ''), 120), left(coalesce(p_row->>'truckName', ''), 80),
            left(coalesce(p_row->>'verdict', ''), 20), coalesce((p_row->>'spacePct')::numeric, 0),
            coalesce((p_row->>'qty')::int, 0), coalesce((p_row->>'totalWt')::numeric, 0), v_data)
    returning * into v_new;
  else
    update public.truck_loads set
      po_ref = left(coalesce(p_row->>'poRef', ''), 120), truck_name = left(coalesce(p_row->>'truckName', ''), 80),
      verdict = left(coalesce(p_row->>'verdict', ''), 20), space_pct = coalesce((p_row->>'spacePct')::numeric, 0),
      qty = coalesce((p_row->>'qty')::int, 0), total_wt = coalesce((p_row->>'totalWt')::numeric, 0),
      data = v_data, deleted_at = null, updated_at = now()
    where id = v_id returning * into v_new;
  end if;
  return jsonb_build_object('success', true, 'row', public.tl_row_(v_new));
end $function$;

-- The user's own saved plans, newest first (p_since null = all live rows; else changes after it, for the
-- 5 s sync). Soft-deleted rows older than 60 days are purged here.
create or replace function public.tl_list(p_token text, p_since timestamptz default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare c jsonb := public.tl_ctx_(p_token); v_uid uuid; v_now timestamptz := clock_timestamp();
begin
  if not (c->>'ok')::boolean then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  v_uid := (c->>'uid')::uuid;
  delete from public.truck_loads where owner_uid = v_uid and deleted_at is not null and deleted_at < now() - interval '60 days';
  return jsonb_build_object('success', true, 'now', v_now,
    'rows', coalesce((select jsonb_agg(x.j order by x.upd desc) from (
                        select public.tl_row_(r) as j, r.updated_at as upd
                          from public.truck_loads r
                         where r.owner_uid = v_uid
                           and (p_since is null or r.updated_at > p_since - interval '2 seconds')
                           and (p_since is not null or r.deleted_at is null)
                         order by r.updated_at desc
                         limit 200) x), '[]'::jsonb));
end $function$;

-- Soft delete one of the user's own plans.
create or replace function public.tl_delete(p_token text, p_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare c jsonb := public.tl_ctx_(p_token); v public.truck_loads;
begin
  if not (c->>'ok')::boolean then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  update public.truck_loads set deleted_at = now(), updated_at = now()
   where id = p_id and owner_uid = (c->>'uid')::uuid and deleted_at is null returning * into v;
  return jsonb_build_object('success', true, 'id', p_id, 'found', v.id is not null);
end $function$;

-- The internal helper (name ends in _) is never called by a page: revoke it from the public roles
-- (Security Phase 1B rule). The three tl_* RPCs stay callable by the anon / authenticated key; they
-- check the token themselves.
revoke all on function public.tl_ctx_(text) from public, anon, authenticated;
revoke all on function public.tl_row_(public.truck_loads) from public, anon, authenticated;
grant execute on function public.tl_save(text, jsonb)        to anon, authenticated;
grant execute on function public.tl_list(text, timestamptz)  to anon, authenticated;
grant execute on function public.tl_delete(text, uuid)       to anon, authenticated;

-- Is copy me login nahi: har saved plan ek hi "ADMIN" ka hai, sab ko dikhta hai.
create or replace function public.tl_ctx_(p_token text)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('ok', true, 'uid', '00000000-0000-0000-0000-000000000001', 'name', 'ADMIN')
$$;
revoke all on function public.tl_ctx_(text) from public, anon, authenticated;
alter table public.truck_loads enable row level security;
revoke all on public.truck_loads from anon, authenticated;

notify pgrst, 'reload schema';
