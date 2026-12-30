-- === 01_no_login_setup.sql ===
-- 01  Bina-login setup
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- App ke server functions har request par "kaun hai" poochte hain. Is copy me login nahi hai, isliye jawab
-- hamesha Admin hai. MATLAB: jiske paas site ka link hai wo sab dekh, badal aur delete kar sakta hai.
create or replace function public.erp_app_session(p_token text, p_app text default null)
returns json language sql stable as $$
  select json_build_object('success', true, 'user', json_build_object(
    'id', '00000000-0000-0000-0000-000000000001', 'name', 'ADMIN', 'primary_role', 'ADMIN_PIN', 'roles', json_build_array('ADMIN_PIN')))
$$;
grant execute on function public.erp_app_session(text, text) to anon, authenticated;


-- === 02_barcode_tables_and_functions.sql ===
-- 02  Barcode app: tables + functions
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- ════════════════════════════════════════════════════════════════════════════
-- AMAZON BARCODE  (2026-11-27)  barcode.html = SARV & AMAZON BARCODE SOFTWARE
-- ────────────────────────────────────────────────────────────────────────────
-- Until now the page kept everything in one browser's localStorage. This file puts the shared data on the server:
--   amz_parents   one row per Parent SKU (brand, HSN, standard packing qty, slave packing type / size, outer box,
--                 size, weight, parent ASIN, custom field values)
--   amz_slaves    one row per Slave SKU (its parent, ASIN, design / colour, title, MRP, selling price, small
--                 photo, custom field values); SKU and ASIN are unique
--   amz_orders    Amazon POs (PO No unique among live orders, ship-to, dates, remarks, items = a copy of each
--                 slave line with its qty); deleted = soft (deleted_at / by / reason)
--   amz_config    'custom_fields' = the global custom field list {parent:[{name}], slave:[{name, printOn4x4}]}
--   amz_log       every save / delete with the row before and after
-- The thermal print QUEUE stays on each device (it is a printer's to-do list, not shared data).
--
-- Access: app key HOME_AMAZON_BARCODE (launcher tile + ERP Tab Visibility, Admin only by default). Everyone with the
-- app may add / edit SKUs and POs; deleting a SKU, deleting a PO, the custom field list and the import are Admin only.
-- Every row has a rev; a save sends the rev it opened, a newer one on the server = CONFLICT (the page reloads).
-- RLS on, no policies: only these SECURITY DEFINER functions touch the tables. Idempotent: run again any time.
-- ════════════════════════════════════════════════════════════════════════════

create table if not exists public.amz_parents (
  parent_sku         text primary key,
  brand              text not null,
  hsn                text not null default '',
  std_packing_qty    int  not null default 1 check (std_packing_qty >= 1),
  slave_packing_type text not null default '',
  slave_packing      text not null default '',
  outer_box          text not null default '',
  size               text not null default '',
  wt                 text not null default '',
  parent_asin        text not null default '',
  custom             jsonb not null default '{}'::jsonb,
  rev                int  not null default 1,
  created_by         text, created_at timestamptz not null default now(),
  updated_by         text, updated_at timestamptz not null default now()
);
create table if not exists public.amz_slaves (
  sku         text primary key,
  parent_sku  text not null references public.amz_parents(parent_sku) on update cascade,
  asin        text not null,
  color       text not null default '',
  title       text not null default '',
  mrp         numeric(12,2) not null default 0 check (mrp >= 0),
  sp          numeric(12,2) not null default 0 check (sp >= 0),
  image       text,
  custom      jsonb not null default '{}'::jsonb,
  is_active   boolean not null default true,
  sort_no     int  not null default 0,
  rev         int  not null default 1,
  created_by  text, created_at timestamptz not null default now(),
  updated_by  text, updated_at timestamptz not null default now()
);
create unique index if not exists amz_slaves_asin_uq on public.amz_slaves (upper(asin)) where asin <> '';
create index if not exists amz_slaves_parent on public.amz_slaves (parent_sku, sort_no);

create table if not exists public.amz_orders (
  id               uuid primary key default gen_random_uuid(),
  po_no            text not null,
  ship_to_code     text not null default '',
  shipping_address text not null default '',
  packing_date     date,
  dispatch_date    date,
  check_in         text not null default '',
  remarks          text not null default '',
  items            jsonb not null default '[]'::jsonb,
  rev              int  not null default 1,
  created_by       text, created_at timestamptz not null default now(),
  updated_by       text, updated_at timestamptz not null default now(),
  deleted_at       timestamptz, deleted_by text, delete_reason text
);
create unique index if not exists amz_orders_po_uq on public.amz_orders (upper(po_no)) where deleted_at is null;

create table if not exists public.amz_config (
  key        text primary key,
  value      jsonb not null,
  updated_by text, updated_at timestamptz not null default now()
);
create table if not exists public.amz_log (
  id      bigserial primary key,
  at      timestamptz not null default now(),
  by_name text, by_id text,
  kind    text not null,           -- PARENT / SLAVE / ORDER / CONFIG / IMPORT
  key     text,
  action  text not null,           -- ADD / EDIT / DELETE
  before  jsonb, after jsonb
);

alter table public.amz_parents enable row level security;
alter table public.amz_slaves  enable row level security;
alter table public.amz_orders  enable row level security;
alter table public.amz_config  enable row level security;
alter table public.amz_log     enable row level security;
revoke all on public.amz_parents, public.amz_slaves, public.amz_orders, public.amz_config, public.amz_log from anon, authenticated;

-- ── helpers (never called by a page) ───────────────────────────────────────
create or replace function public.amz_ctx_(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare v jsonb;
begin
  begin
    v := to_jsonb(public.erp_app_session(p_token, 'HOME_AMAZON_BARCODE'));
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'SESSION_CHECK_FAILED');
  end;
  if jsonb_typeof(v) = 'string' then v := (v #>> '{}')::jsonb; end if;
  if coalesce((v->>'success')::boolean, false) is not true then
    return jsonb_build_object('ok', false, 'error', coalesce(v->>'error', 'NO_SESSION'));
  end if;
  return jsonb_build_object('ok', true, 'uid', v->'user'->>'id', 'name', coalesce(v->'user'->>'name', ''),
    'admin', coalesce(v->'user'->'roles', '[]'::jsonb) ? 'ADMIN_PIN' or coalesce(v->'user'->>'primary_role', '') = 'ADMIN_PIN');
end $$;

-- a text field: trimmed, inner spaces squeezed, at most n characters
create or replace function public.amz_txt_(p jsonb, k text, n int default 200)
returns text language sql immutable as $$
  select left(regexp_replace(btrim(coalesce(p->>k, '')), '\s+', ' ', 'g'), n)
$$;
create or replace function public.amz_num_(p jsonb, k text)
returns numeric language plpgsql immutable as $$
begin
  return round(coalesce(nullif(btrim(coalesce(p->>k, '')), '')::numeric, 0), 2);
exception when others then return null;
end $$;
-- custom field values: an object of short texts only
create or replace function public.amz_custom_(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(left(btrim(k), 60), left(btrim(v), 200)), '{}'::jsonb)
    from jsonb_each_text(case when jsonb_typeof(p) = 'object' then p else '{}'::jsonb end) e(k, v)
   where btrim(k) <> '' and btrim(v) <> ''
$$;

create or replace function public.amz_parent_json_(r public.amz_parents)
returns jsonb language sql stable as $$
  select jsonb_build_object('parentSku', r.parent_sku, 'brand', r.brand, 'hsn', r.hsn, 'stdPackingQty', r.std_packing_qty,
    'slavePackingType', r.slave_packing_type, 'slavePacking', r.slave_packing, 'outerBox', r.outer_box, 'size', r.size,
    'wt', r.wt, 'parentAsin', r.parent_asin, 'custom', r.custom, 'rev', r.rev, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;
create or replace function public.amz_slave_json_(r public.amz_slaves)
returns jsonb language sql stable as $$
  select jsonb_build_object('sku', r.sku, 'parentSku', r.parent_sku, 'asin', r.asin, 'color', r.color, 'title', r.title,
    'mrp', r.mrp, 'sp', r.sp, 'customImage', r.image, 'custom', r.custom, 'active', r.is_active, 'sortNo', r.sort_no, 'rev', r.rev,
    'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;
create or replace function public.amz_order_json_(r public.amz_orders)
returns jsonb language sql stable as $$
  select jsonb_build_object('id', r.id, 'poNumber', r.po_no, 'shipToCode', r.ship_to_code, 'shippingAddress', r.shipping_address,
    'packingDate', r.packing_date, 'dispatchDate', r.dispatch_date, 'checkInDate', r.check_in, 'remarks', r.remarks,
    'items', r.items, 'rev', r.rev, 'createdBy', r.created_by, 'createdAt', r.created_at, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

-- checks + writes one parent from the page's object (new = insert, else update with the rev check)
create or replace function public.amz_parent_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_brand text := upper(public.amz_txt_(p, 'brand', 40));
  v_std int;
  old public.amz_parents; r public.amz_parents;
begin
  if v_sku = '' or v_sku ~ '\s' then return jsonb_build_object('success', false, 'error', 'BAD_PARENT_SKU'); end if;
  if v_brand = '' then return jsonb_build_object('success', false, 'error', 'BRAND_REQUIRED'); end if;
  begin v_std := (p->>'stdPackingQty')::int; exception when others then v_std := null; end;
  if v_std is null or v_std < 1 or v_std > 10000 then return jsonb_build_object('success', false, 'error', 'BAD_STD_QTY'); end if;
  select * into old from public.amz_parents where parent_sku = v_sku for update;
  if p_new and found then return jsonb_build_object('success', false, 'error', 'PARENT_EXISTS', 'key', v_sku); end if;
  if not p_new and not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_sku); end if;
  if not p_new and p_rev is not null and old.rev <> p_rev then
    return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_parent_json_(old));
  end if;
  if p_new then
    insert into public.amz_parents (parent_sku, brand, hsn, std_packing_qty, slave_packing_type, slave_packing, outer_box, size, wt, parent_asin, custom, created_by, updated_by)
    values (v_sku, v_brand, public.amz_txt_(p, 'hsn', 12), v_std, upper(public.amz_txt_(p, 'slavePackingType', 30)), public.amz_txt_(p, 'slavePacking', 40),
            public.amz_txt_(p, 'outerBox', 40), public.amz_txt_(p, 'size', 40), public.amz_txt_(p, 'wt', 20), upper(public.amz_txt_(p, 'parentAsin', 40)),
            public.amz_custom_(p->'custom'), c->>'name', c->>'name')
    returning * into r;
  else
    update public.amz_parents set brand = v_brand, hsn = public.amz_txt_(p, 'hsn', 12), std_packing_qty = v_std,
           slave_packing_type = upper(public.amz_txt_(p, 'slavePackingType', 30)), slave_packing = public.amz_txt_(p, 'slavePacking', 40),
           outer_box = public.amz_txt_(p, 'outerBox', 40), size = public.amz_txt_(p, 'size', 40), wt = public.amz_txt_(p, 'wt', 20),
           parent_asin = upper(public.amz_txt_(p, 'parentAsin', 40)), custom = public.amz_custom_(p->'custom'),
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where parent_sku = v_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'PARENT', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_parent_json_(r));
end $$;

create or replace function public.amz_slave_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'sku', 80));
  v_old_sku text := coalesce(nullif(upper(public.amz_txt_(p, 'oldSku', 80)), ''), v_sku);
  v_par text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_asin text := upper(replace(public.amz_txt_(p, 'asin', 40), ' ', ''));
  v_mrp numeric := public.amz_num_(p, 'mrp');
  v_sp numeric := public.amz_num_(p, 'sp');
  v_img text := nullif(p->>'customImage', '');
  v_active boolean := coalesce((p->>'active')::boolean, true);
  old public.amz_slaves; r public.amz_slaves; v_dup text;
begin
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  if v_asin = '' then return jsonb_build_object('success', false, 'error', 'ASIN_REQUIRED', 'key', v_sku); end if;
  if public.amz_txt_(p, 'title', 500) = '' then return jsonb_build_object('success', false, 'error', 'TITLE_REQUIRED', 'key', v_sku); end if;
  if v_mrp is null or v_sp is null or v_mrp <= 0 or v_sp <= 0 then return jsonb_build_object('success', false, 'error', 'BAD_PRICE', 'key', v_sku); end if;
  if v_sp > v_mrp then return jsonb_build_object('success', false, 'error', 'SP_ABOVE_MRP', 'key', v_sku); end if;
  if v_img is not null and (v_img !~ '^data:image/(jpeg|png|webp);base64,' or length(v_img) > 300000) then
    return jsonb_build_object('success', false, 'error', 'BAD_IMAGE', 'key', v_sku);
  end if;
  if not exists (select 1 from public.amz_parents where parent_sku = v_par) then
    return jsonb_build_object('success', false, 'error', 'NO_PARENT', 'key', v_par);
  end if;
  if p_new then
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    select * into old from public.amz_slaves where sku = v_sku for update;
    if found then return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku); end if;
    insert into public.amz_slaves (sku, parent_sku, asin, color, title, mrp, sp, image, custom, is_active, sort_no, created_by, updated_by)
    values (v_sku, v_par, v_asin, upper(public.amz_txt_(p, 'color', 60)), public.amz_txt_(p, 'title', 500), v_mrp, v_sp, v_img,
            public.amz_custom_(p->'custom'), v_active,
            coalesce((select max(sort_no) + 1 from public.amz_slaves where parent_sku = v_par), 0), c->>'name', c->>'name')
    returning * into r;
  else
    select * into old from public.amz_slaves where sku = v_old_sku for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_old_sku); end if;
    if p_rev is not null and old.rev <> p_rev then
      return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
    end if;
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_old_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    if v_sku <> v_old_sku and exists (select 1 from public.amz_slaves where sku = v_sku) then
      return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku);
    end if;
    update public.amz_slaves set sku = v_sku, parent_sku = v_par, asin = v_asin, color = upper(public.amz_txt_(p, 'color', 60)),
           title = public.amz_txt_(p, 'title', 500), mrp = v_mrp, sp = v_sp,
           image = case when p ? 'customImage' then v_img else image end,
           custom = public.amz_custom_(p->'custom'),
           is_active = case when p ? 'active' then v_active else is_active end,
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where sku = v_old_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) - 'image' end, to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

revoke all on function public.amz_ctx_(text) from public, anon, authenticated;
revoke all on function public.amz_txt_(jsonb, text, int) from public, anon, authenticated;
revoke all on function public.amz_num_(jsonb, text) from public, anon, authenticated;
revoke all on function public.amz_custom_(jsonb) from public, anon, authenticated;
revoke all on function public.amz_parent_json_(public.amz_parents) from public, anon, authenticated;
revoke all on function public.amz_slave_json_(public.amz_slaves) from public, anon, authenticated;
revoke all on function public.amz_order_json_(public.amz_orders) from public, anon, authenticated;
revoke all on function public.amz_parent_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;
revoke all on function public.amz_slave_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;

-- ── page RPCs ──────────────────────────────────────────────────────────────
-- everything the page shows: the catalog (parents with their slaves), live orders, the custom field list
create or replace function public.amz_load(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token);
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  return jsonb_build_object('success', true,
    'me', jsonb_build_object('name', c->>'name', 'admin', (c->>'admin')::boolean),
    'catalog', coalesce((select jsonb_agg(public.amz_parent_json_(p) || jsonb_build_object('slaves',
        coalesce((select jsonb_agg(public.amz_slave_json_(s) order by s.sort_no, s.sku) from public.amz_slaves s where s.parent_sku = p.parent_sku), '[]'::jsonb))
        order by p.created_at, p.parent_sku) from public.amz_parents p), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(public.amz_order_json_(o) order by o.created_at desc) from public.amz_orders o where o.deleted_at is null), '[]'::jsonb),
    'customFields', coalesce((select value from public.amz_config where key = 'custom_fields'), '{"parent":[],"slave":[]}'::jsonb));
end $$;

-- one parent; a NEW parent may bring its first slaves (p_slaves), all saved together or none
create or replace function public.amz_parent_save(p_token text, p_row jsonb, p_new boolean, p_rev int default null, p_slaves jsonb default '[]'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); r jsonb; s jsonb; x jsonb; v_out jsonb := '[]'::jsonb; v_par text;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  r := public.amz_parent_put_(c, p_row, coalesce(p_new, false), p_rev);
  if not coalesce((r->>'success')::boolean, false) then return r; end if;
  v_par := r->'row'->>'parentSku';
  if coalesce(p_new, false) and jsonb_typeof(p_slaves) = 'array' then
    for s in select * from jsonb_array_elements(p_slaves) loop
      x := public.amz_slave_put_(c, s || jsonb_build_object('parentSku', v_par), true, null);
      -- one bad slave line: nothing of this new parent is kept (the page shows which line)
      if not coalesce((x->>'success')::boolean, false) then raise exception 'AMZ_SLAVE|%', x::text; end if;
      v_out := v_out || (x->'row');
    end loop;
  end if;
  return r || jsonb_build_object('slaves', v_out);
exception when raise_exception then
  if sqlerrm like 'AMZ_SLAVE|%' then return substr(sqlerrm, 11)::jsonb; end if;
  raise;
end $$;

create or replace function public.amz_slave_save(p_token text, p_row jsonb, p_new boolean, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token);
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  return public.amz_slave_put_(c, p_row, coalesce(p_new, false), p_rev);
end $$;

create or replace function public.amz_slave_toggle(p_token text, p_sku text, p_active boolean, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_sku text := upper(btrim(coalesce(p_sku, '')));
  old public.amz_slaves; r public.amz_slaves;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  select * into old from public.amz_slaves where sku = v_sku for update;
  if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_sku); end if;
  if p_rev is not null and old.rev <> p_rev then
    return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
  end if;
  update public.amz_slaves
     set is_active = coalesce(p_active, not is_active),
         rev = rev + 1, updated_by = c->>'name', updated_at = now()
   where sku = v_sku returning * into r;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, 'EDIT', to_jsonb(old) - 'image', to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

-- Admin: a slave, or a parent that has no slaves left
create or replace function public.amz_item_delete(p_token text, p_kind text, p_key text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); v_kind text := upper(coalesce(p_kind, '')); v_key text := upper(btrim(coalesce(p_key, ''))); o jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  if v_kind = 'SLAVE' then
    select to_jsonb(s) - 'image' into o from public.amz_slaves s where sku = v_key;
    if o is null then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    delete from public.amz_slaves where sku = v_key;
  elsif v_kind = 'PARENT' then
    select to_jsonb(p) into o from public.amz_parents p where parent_sku = v_key;
    if o is null then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    if exists (select 1 from public.amz_slaves where parent_sku = v_key) then return jsonb_build_object('success', false, 'error', 'HAS_SLAVES'); end if;
    delete from public.amz_parents where parent_sku = v_key;
  else
    return jsonb_build_object('success', false, 'error', 'BAD_DATA');
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before) values (c->>'name', c->>'uid', v_kind, v_key, 'DELETE', o);
  return jsonb_build_object('success', true);
end $$;

-- an Amazon PO: every item line must be a slave of the catalog with a whole qty > 0; the line keeps a copy of the
-- slave / parent figures of the day (the server takes them from the catalog, not from the page)
create or replace function public.amz_order_save(p_token text, p_row jsonb, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_id uuid; v_po text := upper(replace(public.amz_txt_(p_row, 'poNumber', 40), ' ', ''));
  it jsonb; v_items jsonb := '[]'::jsonb; v_qty int; s record; old public.amz_orders; r public.amz_orders;
  v_pd date; v_dd date;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if v_po = '' then return jsonb_build_object('success', false, 'error', 'PO_REQUIRED'); end if;
  begin v_id := nullif(p_row->>'id', '')::uuid; exception when others then v_id := null; end;
  begin v_pd := nullif(p_row->>'packingDate', '')::date; v_dd := nullif(p_row->>'dispatchDate', '')::date;
  exception when others then return jsonb_build_object('success', false, 'error', 'BAD_DATE'); end;
  if v_pd is not null and v_dd is not null and v_dd < v_pd then return jsonb_build_object('success', false, 'error', 'DISPATCH_BEFORE_PACKING'); end if;
  for it in select * from jsonb_array_elements(case when jsonb_typeof(p_row->'items') = 'array' then p_row->'items' else '[]'::jsonb end) loop
    begin v_qty := (it->>'qty')::int; exception when others then v_qty := 0; end;
    if coalesce(v_qty, 0) <= 0 then continue; end if;
    if v_qty > 100000 then return jsonb_build_object('success', false, 'error', 'BAD_QTY', 'key', it->>'sku'); end if;
    select sl.sku, sl.asin, sl.color, sl.title, sl.mrp, sl.sp, sl.custom, p.parent_sku, p.brand, p.hsn, p.std_packing_qty, p.slave_packing_type,
           p.slave_packing, p.outer_box, p.size
      into s from public.amz_slaves sl join public.amz_parents p on p.parent_sku = sl.parent_sku where sl.sku = upper(btrim(it->>'sku'));
    if not found then return jsonb_build_object('success', false, 'error', 'NO_SKU', 'key', it->>'sku'); end if;
    v_items := v_items || jsonb_build_object('parentSku', s.parent_sku, 'sku', s.sku, 'asin', s.asin, 'brand', s.brand, 'title', s.title,
      'color', s.color, 'mrp', s.mrp, 'sp', s.sp, 'stdPackingQty', s.std_packing_qty, 'slavePackingType', s.slave_packing_type,
      'slavePacking', s.slave_packing, 'outerBox', s.outer_box, 'hsn', s.hsn, 'size', s.size, 'custom', s.custom, 'qty', v_qty);
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('success', false, 'error', 'NO_ITEMS'); end if;
  if exists (select 1 from public.amz_orders where upper(po_no) = v_po and deleted_at is null and id is distinct from v_id) then
    return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
  end if;
  if v_id is not null then
    select * into old from public.amz_orders where id = v_id and deleted_at is null for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_order_json_(old)); end if;
    update public.amz_orders set po_no = v_po, ship_to_code = upper(public.amz_txt_(p_row, 'shipToCode', 20)),
           shipping_address = upper(public.amz_txt_(p_row, 'shippingAddress', 400)), packing_date = v_pd, dispatch_date = v_dd,
           check_in = public.amz_txt_(p_row, 'checkInDate', 20), remarks = public.amz_txt_(p_row, 'remarks', 400), items = v_items,
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where id = v_id returning * into r;
  else
    insert into public.amz_orders (po_no, ship_to_code, shipping_address, packing_date, dispatch_date, check_in, remarks, items, created_by, updated_by)
    values (v_po, upper(public.amz_txt_(p_row, 'shipToCode', 20)), upper(public.amz_txt_(p_row, 'shippingAddress', 400)), v_pd, v_dd,
            public.amz_txt_(p_row, 'checkInDate', 20), public.amz_txt_(p_row, 'remarks', 400), v_items, c->>'name', c->>'name')
    returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'ORDER', v_po, case when v_id is null then 'ADD' else 'EDIT' end,
          case when v_id is null then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_order_json_(r));
exception when unique_violation then
  return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
end $$;

create or replace function public.amz_order_delete(p_token text, p_id uuid, p_reason text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); r public.amz_orders; v_why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  if v_why is null then return jsonb_build_object('success', false, 'error', 'REASON_REQUIRED'); end if;
  update public.amz_orders set deleted_at = now(), deleted_by = c->>'name', delete_reason = left(v_why, 300)
   where id = p_id and deleted_at is null returning * into r;
  if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before) values (c->>'name', c->>'uid', 'ORDER', r.po_no, 'DELETE', to_jsonb(r));
  return jsonb_build_object('success', true);
end $$;

-- Admin: the global custom field list {parent:[{name}], slave:[{name, printOn4x4}]}
create or replace function public.amz_config_save(p_token text, p_custom jsonb)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); v jsonb; o jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  v := jsonb_build_object(
    'parent', coalesce((select jsonb_agg(distinct jsonb_build_object('name', left(btrim(x->>'name'), 60)))
                          from jsonb_array_elements(case when jsonb_typeof(p_custom->'parent') = 'array' then p_custom->'parent' else '[]' end) x
                         where btrim(coalesce(x->>'name', '')) <> ''), '[]'::jsonb),
    'slave', coalesce((select jsonb_agg(distinct jsonb_build_object('name', left(btrim(x->>'name'), 60), 'printOn4x4', coalesce((x->>'printOn4x4')::boolean, false)))
                         from jsonb_array_elements(case when jsonb_typeof(p_custom->'slave') = 'array' then p_custom->'slave' else '[]' end) x
                        where btrim(coalesce(x->>'name', '')) <> ''), '[]'::jsonb));
  select value into o from public.amz_config where key = 'custom_fields';
  insert into public.amz_config (key, value, updated_by) values ('custom_fields', v, c->>'name')
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after) values (c->>'name', c->>'uid', 'CONFIG', 'custom_fields', 'EDIT', o, v);
  return jsonb_build_object('success', true, 'customFields', v);
end $$;

-- Admin, once: the catalog / orders a browser had in its own storage (or the built-in PDF v9 list).
-- Only what the server does not have yet is added; nothing is ever overwritten. Bad lines are skipped and listed.
create or replace function public.amz_import(p_token text, p_catalog jsonb, p_orders jsonb default '[]'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token); p jsonb; s jsonb; o jsonb; r jsonb;
  n_p int := 0; n_s int := 0; n_o int := 0; v_skip jsonb := '[]'::jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  for p in select * from jsonb_array_elements(case when jsonb_typeof(p_catalog) = 'array' then p_catalog else '[]' end) loop
    if not exists (select 1 from public.amz_parents where parent_sku = upper(btrim(coalesce(p->>'parentSku', '')))) then
      r := public.amz_parent_put_(c, p, true, null);
      if coalesce((r->>'success')::boolean, false) then n_p := n_p + 1;
      else v_skip := v_skip || jsonb_build_object('key', p->>'parentSku', 'error', r->>'error'); continue; end if;
    end if;
    for s in select * from jsonb_array_elements(case when jsonb_typeof(p->'slaves') = 'array' then p->'slaves' else '[]' end) loop
      if exists (select 1 from public.amz_slaves where sku = upper(btrim(coalesce(s->>'sku', ''))))
         then continue; end if;
      r := public.amz_slave_put_(c, s || jsonb_build_object('parentSku', upper(btrim(p->>'parentSku'))), true, null);
      if coalesce((r->>'success')::boolean, false) then n_s := n_s + 1;
      else v_skip := v_skip || jsonb_build_object('key', s->>'sku', 'error', r->>'error', 'other', r->>'other'); end if;
    end loop;
  end loop;
  for o in select * from jsonb_array_elements(case when jsonb_typeof(p_orders) = 'array' then p_orders else '[]' end) loop
    if exists (select 1 from public.amz_orders where upper(po_no) = upper(replace(btrim(coalesce(o->>'poNumber', '')), ' ', '')) and deleted_at is null) then continue; end if;
    r := public.amz_order_save(p_token, o - 'id', null);
    if coalesce((r->>'success')::boolean, false) then n_o := n_o + 1;
    else v_skip := v_skip || jsonb_build_object('key', o->>'poNumber', 'error', r->>'error'); end if;
  end loop;
  insert into public.amz_log (by_name, by_id, kind, key, action, after)
  values (c->>'name', c->>'uid', 'IMPORT', null, 'ADD', jsonb_build_object('parents', n_p, 'slaves', n_s, 'orders', n_o, 'skipped', v_skip));
  return jsonb_build_object('success', true, 'parents', n_p, 'slaves', n_s, 'orders', n_o, 'skipped', v_skip);
end $$;

revoke all on function public.amz_load(text) from public;
revoke all on function public.amz_parent_save(text, jsonb, boolean, int, jsonb) from public;
revoke all on function public.amz_slave_save(text, jsonb, boolean, int) from public;
revoke all on function public.amz_slave_toggle(text, text, boolean, int) from public;
revoke all on function public.amz_item_delete(text, text, text) from public;
revoke all on function public.amz_order_save(text, jsonb, int) from public;
revoke all on function public.amz_order_delete(text, uuid, text) from public;
revoke all on function public.amz_config_save(text, jsonb) from public;
revoke all on function public.amz_import(text, jsonb, jsonb) from public;
grant execute on function public.amz_load(text) to anon, authenticated;
grant execute on function public.amz_parent_save(text, jsonb, boolean, int, jsonb) to anon, authenticated;
grant execute on function public.amz_slave_save(text, jsonb, boolean, int) to anon, authenticated;
grant execute on function public.amz_slave_toggle(text, text, boolean, int) to anon, authenticated;
grant execute on function public.amz_item_delete(text, text, text) to anon, authenticated;
grant execute on function public.amz_order_save(text, jsonb, int) to anon, authenticated;
grant execute on function public.amz_order_delete(text, uuid, text) to anon, authenticated;
grant execute on function public.amz_config_save(text, jsonb) to anon, authenticated;
grant execute on function public.amz_import(text, jsonb, jsonb) to anon, authenticated;


-- === 03_sticker_layouts.sql ===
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


-- === 04_loose_pcs_plan.sql ===
-- 04  Loose pcs ka tarika
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- AMAZON_LOOSE_PLAN_MIGRATION.sql  (2026-12-08)  —  barcode.html › Accept Amazon PO, Truck-load.html
-- A PO remembers, per Parent SKU, how its loose pcs are packed: SEPARATE / FILL / EVEN / MIX
-- (amz_orders.loose_plan = {"<parent sku>": "<method>"}; the box maths is in www/amz-boxes.js).
-- Run AFTER AMAZON_BARCODE_MIGRATION.sql, and again if that file is ever re-run. Idempotent.

alter table public.amz_orders add column if not exists loose_plan jsonb not null default '{}'::jsonb;

create or replace function public.amz_order_json_(r public.amz_orders)
returns jsonb language sql stable as $$
  select jsonb_build_object('id', r.id, 'poNumber', r.po_no, 'shipToCode', r.ship_to_code, 'shippingAddress', r.shipping_address,
    'packingDate', r.packing_date, 'dispatchDate', r.dispatch_date, 'checkInDate', r.check_in, 'remarks', r.remarks,
    'items', r.items, 'loosePlan', r.loose_plan, 'rev', r.rev, 'createdBy', r.created_by, 'createdAt', r.created_at, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

create or replace function public.amz_order_save(p_token text, p_row jsonb, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_id uuid; v_po text := upper(replace(public.amz_txt_(p_row, 'poNumber', 40), ' ', ''));
  it jsonb; v_items jsonb := '[]'::jsonb; v_qty int; s record; old public.amz_orders; r public.amz_orders;
  v_pd date; v_dd date; v_plan jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if v_po = '' then return jsonb_build_object('success', false, 'error', 'PO_REQUIRED'); end if;
  begin v_id := nullif(p_row->>'id', '')::uuid; exception when others then v_id := null; end;
  begin v_pd := nullif(p_row->>'packingDate', '')::date; v_dd := nullif(p_row->>'dispatchDate', '')::date;
  exception when others then return jsonb_build_object('success', false, 'error', 'BAD_DATE'); end;
  if v_pd is not null and v_dd is not null and v_dd < v_pd then return jsonb_build_object('success', false, 'error', 'DISPATCH_BEFORE_PACKING'); end if;
  for it in select * from jsonb_array_elements(case when jsonb_typeof(p_row->'items') = 'array' then p_row->'items' else '[]'::jsonb end) loop
    begin v_qty := (it->>'qty')::int; exception when others then v_qty := 0; end;
    if coalesce(v_qty, 0) <= 0 then continue; end if;
    if v_qty > 100000 then return jsonb_build_object('success', false, 'error', 'BAD_QTY', 'key', it->>'sku'); end if;
    select sl.sku, sl.asin, sl.color, sl.title, sl.mrp, sl.sp, sl.custom, p.parent_sku, p.brand, p.hsn, p.std_packing_qty, p.slave_packing_type,
           p.slave_packing, p.outer_box, p.size
      into s from public.amz_slaves sl join public.amz_parents p on p.parent_sku = sl.parent_sku where sl.sku = upper(btrim(it->>'sku'));
    if not found then return jsonb_build_object('success', false, 'error', 'NO_SKU', 'key', it->>'sku'); end if;
    v_items := v_items || jsonb_build_object('parentSku', s.parent_sku, 'sku', s.sku, 'asin', s.asin, 'brand', s.brand, 'title', s.title,
      'color', s.color, 'mrp', s.mrp, 'sp', s.sp, 'stdPackingQty', s.std_packing_qty, 'slavePackingType', s.slave_packing_type,
      'slavePacking', s.slave_packing, 'outerBox', s.outer_box, 'hsn', s.hsn, 'size', s.size, 'custom', s.custom, 'qty', v_qty);
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('success', false, 'error', 'NO_ITEMS'); end if;
  -- the loose pcs choice of each Parent SKU in this PO; a page that sends none keeps what was saved
  v_plan := case when p_row ? 'loosePlan' then p_row->'loosePlan' else (select loose_plan from public.amz_orders where id = v_id) end;
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) into v_plan
    from jsonb_each(case when jsonb_typeof(v_plan) = 'object' then v_plan else '{}'::jsonb end) e
   where e.value in ('"SEPARATE"'::jsonb, '"FILL"'::jsonb, '"EVEN"'::jsonb, '"MIX"'::jsonb)
     and exists (select 1 from jsonb_array_elements(v_items) i where i->>'parentSku' = e.key);
  if exists (select 1 from public.amz_orders where upper(po_no) = v_po and deleted_at is null and id is distinct from v_id) then
    return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
  end if;
  if v_id is not null then
    select * into old from public.amz_orders where id = v_id and deleted_at is null for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_order_json_(old)); end if;
    update public.amz_orders set po_no = v_po, ship_to_code = upper(public.amz_txt_(p_row, 'shipToCode', 60)),
           shipping_address = upper(public.amz_txt_(p_row, 'shippingAddress', 400)), packing_date = v_pd, dispatch_date = v_dd,
           check_in = public.amz_txt_(p_row, 'checkInDate', 20), remarks = public.amz_txt_(p_row, 'remarks', 400), items = v_items,
           loose_plan = v_plan, rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where id = v_id returning * into r;
  else
    insert into public.amz_orders (po_no, ship_to_code, shipping_address, packing_date, dispatch_date, check_in, remarks, items, loose_plan, created_by, updated_by)
    values (v_po, upper(public.amz_txt_(p_row, 'shipToCode', 60)), upper(public.amz_txt_(p_row, 'shippingAddress', 400)), v_pd, v_dd,
            public.amz_txt_(p_row, 'checkInDate', 20), public.amz_txt_(p_row, 'remarks', 400), v_items, v_plan, c->>'name', c->>'name')
    returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'ORDER', v_po, case when v_id is null then 'ADD' else 'EDIT' end,
          case when v_id is null then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_order_json_(r));
exception when unique_violation then
  return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
end $$;

notify pgrst, 'reload schema';


-- === 05_po_confirmation_ship_to.sql ===
-- 05  PO Confirmation + Ship To
-- NAYE Supabase project ke SQL Editor me chalayein. Files number ke kram se. Dobara chalana safe hai.

-- AMAZON_PO_CONFIRM_MIGRATION.sql  (2026-12-08)  —  barcode.html
--   * PO Confirmation Yes / No. Not confirmed: the PO No. is an automatic token (TKN-0001, ...) and a Demanded
--     Shipping Address is required; later it is edited to Yes with the actual Amazon PO No. (the token stays on
--     the PO). A confirmed PO cannot be made unconfirmed.
--   * Ship To tab: the Ship To Location Codes with their addresses (amz_ship_to), used to fill the PO form.
--     The first run takes in the codes already saved on POs.
-- Run AFTER AMAZON_LOOSE_PLAN_MIGRATION.sql (and again if that one or the base Amazon SQL is re-run). Idempotent.

alter table public.amz_orders add column if not exists confirmed boolean not null default true;
alter table public.amz_orders add column if not exists token_no text;
alter table public.amz_orders add column if not exists demanded_address text not null default '';
create unique index if not exists amz_orders_token_uq on public.amz_orders (token_no) where token_no is not null;

create table if not exists public.amz_counter (name text primary key, last int not null default 0);
create table if not exists public.amz_ship_to (
  code       text primary key,
  address    text not null,
  rev        int not null default 1,
  created_by text, created_at timestamptz not null default now(),
  updated_by text, updated_at timestamptz not null default now()
);
alter table public.amz_counter enable row level security;
alter table public.amz_ship_to enable row level security;
revoke all on public.amz_counter, public.amz_ship_to from anon, authenticated;

insert into public.amz_ship_to (code, address, created_by, updated_by)
select distinct on (upper(ship_to_code)) upper(ship_to_code), shipping_address, 'FROM SAVED POS', 'FROM SAVED POS'
  from public.amz_orders
 where deleted_at is null and ship_to_code <> '' and shipping_address <> '' and not exists (select 1 from public.amz_ship_to)
 order by upper(ship_to_code), updated_at desc;

create or replace function public.amz_token_fmt_(n int)
returns text language sql immutable as $$ select 'TKN-' || case when n < 10000 then lpad(n::text, 4, '0') else n::text end $$;
revoke all on function public.amz_token_fmt_(int) from public, anon, authenticated;

create or replace function public.amz_order_json_(r public.amz_orders)
returns jsonb language sql stable as $$
  select jsonb_build_object('id', r.id, 'poNumber', r.po_no, 'shipToCode', r.ship_to_code, 'shippingAddress', r.shipping_address,
    'packingDate', r.packing_date, 'dispatchDate', r.dispatch_date, 'checkInDate', r.check_in, 'remarks', r.remarks,
    'items', r.items, 'loosePlan', r.loose_plan, 'confirmed', r.confirmed, 'token', r.token_no, 'demandedAddress', r.demanded_address, 'rev', r.rev, 'createdBy', r.created_by, 'createdAt', r.created_at, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

create or replace function public.amz_order_save(p_token text, p_row jsonb, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_id uuid; v_po text := upper(replace(public.amz_txt_(p_row, 'poNumber', 40), ' ', ''));
  it jsonb; v_items jsonb := '[]'::jsonb; v_qty int; s record; old public.amz_orders; r public.amz_orders;
  v_pd date; v_dd date; v_plan jsonb; v_conf boolean; v_dem text; v_token text; v_n int;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  begin v_id := nullif(p_row->>'id', '')::uuid; exception when others then v_id := null; end;
  if v_id is not null then
    select * into old from public.amz_orders where id = v_id and deleted_at is null for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  end if;
  -- PO Confirmation: a page that sends none keeps what the PO is (a new one = confirmed)
  v_conf := coalesce((p_row->>'confirmed') = 'true', old.confirmed, true);
  if p_row->>'confirmed' = 'false' then v_conf := false; end if;
  if v_id is not null and old.confirmed and not v_conf then return jsonb_build_object('success', false, 'error', 'ALREADY_CONFIRMED'); end if;
  v_dem := case when v_id is not null and not (p_row ? 'demandedAddress') then old.demanded_address else upper(public.amz_txt_(p_row, 'demandedAddress', 400)) end;
  v_token := old.token_no;
  if v_conf then
    if v_po = '' then return jsonb_build_object('success', false, 'error', 'PO_REQUIRED'); end if;
    if v_po like 'TKN-%' then return jsonb_build_object('success', false, 'error', 'TOKEN_AS_PO'); end if;
  elsif coalesce(v_dem, '') = '' then
    return jsonb_build_object('success', false, 'error', 'DEMANDED_REQUIRED');
  end if;
  begin v_pd := nullif(p_row->>'packingDate', '')::date; v_dd := nullif(p_row->>'dispatchDate', '')::date;
  exception when others then return jsonb_build_object('success', false, 'error', 'BAD_DATE'); end;
  if v_pd is not null and v_dd is not null and v_dd < v_pd then return jsonb_build_object('success', false, 'error', 'DISPATCH_BEFORE_PACKING'); end if;
  for it in select * from jsonb_array_elements(case when jsonb_typeof(p_row->'items') = 'array' then p_row->'items' else '[]'::jsonb end) loop
    begin v_qty := (it->>'qty')::int; exception when others then v_qty := 0; end;
    if coalesce(v_qty, 0) <= 0 then continue; end if;
    if v_qty > 100000 then return jsonb_build_object('success', false, 'error', 'BAD_QTY', 'key', it->>'sku'); end if;
    select sl.sku, sl.asin, sl.color, sl.title, sl.mrp, sl.sp, sl.custom, p.parent_sku, p.brand, p.hsn, p.std_packing_qty, p.slave_packing_type,
           p.slave_packing, p.outer_box, p.size
      into s from public.amz_slaves sl join public.amz_parents p on p.parent_sku = sl.parent_sku where sl.sku = upper(btrim(it->>'sku'));
    if not found then return jsonb_build_object('success', false, 'error', 'NO_SKU', 'key', it->>'sku'); end if;
    v_items := v_items || jsonb_build_object('parentSku', s.parent_sku, 'sku', s.sku, 'asin', s.asin, 'brand', s.brand, 'title', s.title,
      'color', s.color, 'mrp', s.mrp, 'sp', s.sp, 'stdPackingQty', s.std_packing_qty, 'slavePackingType', s.slave_packing_type,
      'slavePacking', s.slave_packing, 'outerBox', s.outer_box, 'hsn', s.hsn, 'size', s.size, 'custom', s.custom, 'qty', v_qty);
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('success', false, 'error', 'NO_ITEMS'); end if;
  -- the loose pcs choice of each Parent SKU in this PO; a page that sends none keeps what was saved
  v_plan := case when p_row ? 'loosePlan' then p_row->'loosePlan' else (select loose_plan from public.amz_orders where id = v_id) end;
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) into v_plan
    from jsonb_each(case when jsonb_typeof(v_plan) = 'object' then v_plan else '{}'::jsonb end) e
   where e.value in ('"SEPARATE"'::jsonb, '"FILL"'::jsonb, '"EVEN"'::jsonb, '"MIX"'::jsonb)
     and exists (select 1 from jsonb_array_elements(v_items) i where i->>'parentSku' = e.key);
  if v_conf and exists (select 1 from public.amz_orders where upper(po_no) = v_po and deleted_at is null and id is distinct from v_id) then
    return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
  end if;
  -- not confirmed = the PO No. is a token; taken only now, after every check, so a refused save uses none
  if not v_conf then
    if v_token is null then
      insert into public.amz_counter (name, last) values ('PO_TOKEN', 1)
        on conflict (name) do update set last = public.amz_counter.last + 1 returning last into v_n;
      v_token := public.amz_token_fmt_(v_n);
    end if;
    v_po := v_token;
  end if;
  if v_id is not null then
    select * into old from public.amz_orders where id = v_id and deleted_at is null for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_order_json_(old)); end if;
    update public.amz_orders set po_no = v_po, ship_to_code = upper(public.amz_txt_(p_row, 'shipToCode', 60)),
           shipping_address = upper(public.amz_txt_(p_row, 'shippingAddress', 400)), packing_date = v_pd, dispatch_date = v_dd,
           check_in = public.amz_txt_(p_row, 'checkInDate', 20), remarks = public.amz_txt_(p_row, 'remarks', 400), items = v_items,
           loose_plan = v_plan, confirmed = v_conf, token_no = v_token, demanded_address = coalesce(v_dem, ''), rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where id = v_id returning * into r;
  else
    insert into public.amz_orders (po_no, ship_to_code, shipping_address, packing_date, dispatch_date, check_in, remarks, items, loose_plan, confirmed, token_no, demanded_address, created_by, updated_by)
    values (v_po, upper(public.amz_txt_(p_row, 'shipToCode', 60)), upper(public.amz_txt_(p_row, 'shippingAddress', 400)), v_pd, v_dd,
            public.amz_txt_(p_row, 'checkInDate', 20), public.amz_txt_(p_row, 'remarks', 400), v_items, v_plan, v_conf, v_token, coalesce(v_dem, ''), c->>'name', c->>'name')
    returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'ORDER', v_po, case when v_id is null then 'ADD' else 'EDIT' end,
          case when v_id is null then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_order_json_(r));
exception when unique_violation then
  return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
end $$;

-- the Ship To list + the token the next unconfirmed PO would get (shown in the form; the save gives the real one)
create or replace function public.amz_shipto_list(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token);
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  return jsonb_build_object('success', true,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('code', s.code, 'address', s.address, 'rev', s.rev, 'updatedBy', s.updated_by, 'updatedAt', s.updated_at) order by s.code) from public.amz_ship_to s), '[]'::jsonb),
    'nextToken', public.amz_token_fmt_(coalesce((select last from public.amz_counter where name = 'PO_TOKEN'), 0) + 1));
end $$;

create or replace function public.amz_shipto_save(p_token text, p_row jsonb, p_new boolean, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_code text := upper(public.amz_txt_(p_row, 'code', 60));
  v_addr text := upper(public.amz_txt_(p_row, 'address', 400));
  old public.amz_ship_to; r public.amz_ship_to;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if coalesce(v_code, '') = '' then return jsonb_build_object('success', false, 'error', 'CODE_REQUIRED'); end if;
  if coalesce(v_addr, '') = '' then return jsonb_build_object('success', false, 'error', 'ADDRESS_REQUIRED'); end if;
  if p_new then
    insert into public.amz_ship_to (code, address, created_by, updated_by) values (v_code, v_addr, c->>'name', c->>'name')
      on conflict (code) do nothing returning * into r;
    if r.code is null then return jsonb_build_object('success', false, 'error', 'CODE_EXISTS', 'key', v_code); end if;
  else
    select * into old from public.amz_ship_to where code = v_code for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
    if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT'); end if;
    update public.amz_ship_to set address = v_addr, rev = rev + 1, updated_by = c->>'name', updated_at = now() where code = v_code returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SHIPTO', v_code, case when p_new then 'ADD' else 'EDIT' end, case when p_new then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true);
end $$;

create or replace function public.amz_shipto_delete(p_token text, p_code text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); r public.amz_ship_to;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  delete from public.amz_ship_to where code = p_code returning * into r;
  if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before) values (c->>'name', c->>'uid', 'SHIPTO', r.code, 'DELETE', to_jsonb(r));
  return jsonb_build_object('success', true);
end $$;

revoke all on function public.amz_shipto_list(text), public.amz_shipto_save(text, jsonb, boolean, int), public.amz_shipto_delete(text, text) from public;
grant execute on function public.amz_shipto_list(text), public.amz_shipto_save(text, jsonb, boolean, int), public.amz_shipto_delete(text, text) to anon, authenticated;

notify pgrst, 'reload schema';


-- === 06_truck_load.sql ===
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


-- === 07_edit_slave_sku.sql ===
-- 07  Edit Slave SKU (rename Slave SKU in Edit Slave SKU form)
-- NAYE Supabase project ke SQL Editor me chalayein. Dobara chalana safe hai.

create or replace function public.amz_slave_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'sku', 80));
  v_old_sku text := coalesce(nullif(upper(public.amz_txt_(p, 'oldSku', 80)), ''), v_sku);
  v_par text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_asin text := upper(replace(public.amz_txt_(p, 'asin', 40), ' ', ''));
  v_mrp numeric := public.amz_num_(p, 'mrp');
  v_sp numeric := public.amz_num_(p, 'sp');
  v_img text := nullif(p->>'customImage', '');
  old public.amz_slaves; r public.amz_slaves; v_dup text;
begin
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  if v_asin = '' then return jsonb_build_object('success', false, 'error', 'ASIN_REQUIRED', 'key', v_sku); end if;
  if public.amz_txt_(p, 'title', 500) = '' then return jsonb_build_object('success', false, 'error', 'TITLE_REQUIRED', 'key', v_sku); end if;
  if v_mrp is null or v_sp is null or v_mrp <= 0 or v_sp <= 0 then return jsonb_build_object('success', false, 'error', 'BAD_PRICE', 'key', v_sku); end if;
  if v_sp > v_mrp then return jsonb_build_object('success', false, 'error', 'SP_ABOVE_MRP', 'key', v_sku); end if;
  if v_img is not null and (v_img !~ '^data:image/(jpeg|png|webp);base64,' or length(v_img) > 300000) then
    return jsonb_build_object('success', false, 'error', 'BAD_IMAGE', 'key', v_sku);
  end if;
  if not exists (select 1 from public.amz_parents where parent_sku = v_par) then
    return jsonb_build_object('success', false, 'error', 'NO_PARENT', 'key', v_par);
  end if;
  if p_new then
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    select * into old from public.amz_slaves where sku = v_sku for update;
    if found then return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku); end if;
    insert into public.amz_slaves (sku, parent_sku, asin, color, title, mrp, sp, image, custom, sort_no, created_by, updated_by)
    values (v_sku, v_par, v_asin, upper(public.amz_txt_(p, 'color', 60)), public.amz_txt_(p, 'title', 500), v_mrp, v_sp, v_img,
            public.amz_custom_(p->'custom'),
            coalesce((select max(sort_no) + 1 from public.amz_slaves where parent_sku = v_par), 0), c->>'name', c->>'name')
    returning * into r;
  else
    select * into old from public.amz_slaves where sku = v_old_sku for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_old_sku); end if;
    if p_rev is not null and old.rev <> p_rev then
      return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
    end if;
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_old_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    if v_sku <> v_old_sku and exists (select 1 from public.amz_slaves where sku = v_sku) then
      return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku);
    end if;
    update public.amz_slaves set sku = v_sku, parent_sku = v_par, asin = v_asin, color = upper(public.amz_txt_(p, 'color', 60)),
           title = public.amz_txt_(p, 'title', 500), mrp = v_mrp, sp = v_sp,
           image = case when p ? 'customImage' then v_img else image end,
           custom = public.amz_custom_(p->'custom'), rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where sku = v_old_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) - 'image' end, to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

revoke all on function public.amz_slave_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;

notify pgrst, 'reload schema';


-- === 08_etrade_ship_to.sql ===
-- 08  Etrade Marketing India Ship To Locations (37 Amazon FC / Depot addresses)
-- NAYE ya PURANE Supabase project ke SQL Editor me chalayein. Dobara chalana safe hai (on conflict do nothing).

insert into public.amz_ship_to (code, address, created_by, updated_by) values
  ('DED4-GURUGRAM, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED EMPORIUM INDUSTRIAL PARK INDIA PVT LTD RAHAKA AND RANIKA SINGHOLA, VILLAGE RAHAKA, GURUGRAM 122103 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DED1-ALIPUR, NEW DELHI', 'ETRADE MARKETING PRIVATE LIMITED BLOCK C, HORIZON URBAN LOGISTICS PARK - WEST DELHI, VILLAGE NANGLI PUNA, TEHSIL ALIPUR, NORTH WEST DELHI, NEW DELHI 110036 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DED3-FARUKHNAGAR, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED BLOCK J2, FARUKHNAGAR LOGISTICS PARKS LLP, FARUKHNAGAR, GURUGRAM, HARYANA 122506 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DED5-SOHNA, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED EMPORIUM INDUSTRIAL PARKS INDIA PVT LTD, ESR SOHNA LOGISTICS PARK, VILLAGE RAHAKA, TEHSIL SOHNA, GURUGRAM, HARYANA 122103 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEL2-TAURU, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED UNIT NO. 1, KHEWAT/KHATA NO. 373/400, MUSTATIL NO. 31, KILLA NO. 14/2, VILLAGE TAURU, MEWAT (NUH), HARYANA 122105 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEL3-SONIPAT, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED AGSON GLOBAL LOGISTICS PARK, VILLAGE KISHORA, MAIN G.T. ROAD, SONIPAT, HARYANA 131021 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEL4-JAMALPUR, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED KH NO. 18//21, 19//25, 34//5, 6, 7/1 MIN, 14/2/2 MIN, 15/1 MIN, 27, 35//1, 7, 8, 9/1, 9/2, 10/1, 10/2, 11 MIN, 12, 13, 14, VILLAGE JAMALPUR, GURUGRAM, HARYANA 122503 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEL5-BINOLA, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED RECT/KILLA NOS. 38//8/2 MIN, 192//22/1, 196//2/1/1, 37//15/1, 15/2, ADJACENT TO STAREX SCHOOL, VILLAGE BINOLA, NH-8, TEHSIL MANESAR, GURUGRAM, HARYANA 122413 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEL8-SOHNA, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED EMPORIUM INDUSTRIAL PARKS INDIA PVT LTD, ESR SOHNA LOGISTICS PARK, VILLAGE RAHAKA, TEHSIL SOHNA, SOHNA-BALLABGARH ROAD, GURUGRAM, HARYANA 122103 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEX3-BADARPUR, NEW DELHI', 'ETRADE MARKETING PRIVATE LIMITED PLOT NO. A-28 (LOWER GROUND FLOOR), MOHAN CO-OPERATIVE INDUSTRIAL ESTATE, MATHURA ROAD, NEW DELHI 110044 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('DEX8-BADARPUR, NEW DELHI', 'ETRADE MARKETING PRIVATE LIMITED A-29, MOHAN CO-OPERATIVE INDUSTRIAL ESTATE, MATHURA ROAD, BADARPUR, NEW DELHI 110044 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BOM3-BHIWANDI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED 52 K-SQUARE INDUSTRIAL AND LOGISTICS PARK, NEAR PUSHKAR MELA, OFF NH-3, VILLAGE KURUND, TALUKA BHIWANDI, THANE, MAHARASHTRA 421302 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BOM4-BHIWANDI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED WB 10/11, RENAISSANCE INDUSTRIAL PARK, VILLAGE VASHERE, POST AMANE, TALUKA BHIWANDI, DIST. THANE, MAHARASHTRA 421302 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BOM5-BHIWANDI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED RENAISSANCE INDUSTRIAL SMART CITY, KALYAN SAPE ROAD, VASHERE VILLAGE, AMANE POST, BHIWANDI TALUKA, THANE DISTRICT, MAHARASHTRA 421302 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BOM7-BHIWANDI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED BUILDING NO. 5, BGR WAREHOUSING COMPLEX, NEAR SHIV SAGAR HOTEL, VILLAGE VAHULI, BHIWANDI, THANE, MAHARASHTRA 421302 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BOM8-AMRAVATI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED 134/1, KOKARDA, ANJANGAON SURJI BRTS ROAD, AMRAVATI, MAHARASHTRA 444814 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('ISK3-BHIWANDI, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED ROYAL WAREHOUSING AND LOGISTICS LLP, SURVEY NO 45, HISSA NO 4A, VILLAGE PISE, AMANE POST, TALUKA BHIWANDI, SAVAD-PISE ROAD, THANE, MAHARASHTRA 421302 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('NAG1-NAGPUR, MAHARASHTRA', 'ETRADE MARKETING PRIVATE LIMITED TCI SUPPLY CHAIN SOLUTIONS, PLOT NO. 3, KHASRA NO. 104 (PART), 111 (PART), HINGNA P.S., KHAPRI POST OFFICE, NAGPUR, MAHARASHTRA 441108 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('PNQ3-CHAKAN, PUNE', 'ETRADE MARKETING PRIVATE LIMITED BUILDING NO. B01, ESR PUNE ESTATES PVT. LTD., OPP. GRAMPANCHAYAT GODOWN, VILLAGE AMBETHAN, TALUKA KHED, DISTRICT PUNE, MAHARASHTRA 410501 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('AMD2-BAVLA, AHMEDABAD', 'ETRADE MARKETING PRIVATE LIMITED PLOT NO. 120 X AND 119 W2, GALLOPS INDUSTRIAL PARK 1, VILLAGE RAJODA, TALUKA BAVLA, DISTRICT AHMEDABAD, GUJARAT 382220 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BLR4-DEVANAHALLI, BENGALURU', 'ETRADE MARKETING PRIVATE LIMITED PLOT 12/P2 (IT SECTOR), HITECH DEFENCE AND AEROSPACE PARK, DEVANAHALLI, BENGALURU, KARNATAKA 562149 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BLR5-HOSKOTE, BENGALURU', 'ETRADE MARKETING PRIVATE LIMITED SURVEY NO. 38/2, 39 & 40, SOUKYA ROAD, KACHARAKANAHALLI VILLAGE, JADIGENAHALLI HOBLI, HOSKOTE TALUKA, BENGALURU RURAL, KARNATAKA 562114 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BLR7-ANEKAL, BENGALURU', 'ETRADE MARKETING PRIVATE LIMITED SY. NO. 524/1-6, 525/1-6, 526/3-6, 527 MADIVALA VILLAGE & SY. NO. 51/1 THATAHANALLI VILLAGE, KASABA HOBLI, ANEKAL TALUK, BENGALURU, KARNATAKA 562107 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BLR8-DEVANAHALLI, BENGALURU', 'ETRADE MARKETING PRIVATE LIMITED BUILDING 2 (WH 2), PLOT NO. 12/P2 (IT SECTOR), HITECH, DEFENCE AND AEROSPACE PARK, DEVANAHALLI, BENGALURU, KARNATAKA 562149 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BLR9-HOSKOTE, BENGALURU', 'ETRADE MARKETING PRIVATE LIMITED SURVEY NO. 01, DASARATHIMMANAHALLI VILLAGE, KASABA HOBLI, HOSKOTE, BENGALURU RURAL, KARNATAKA 562122 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('MAA4-PONNERI, CHENNAI', 'ETRADE MARKETING PRIVATE LIMITED NO. 1/B, INDOSPACE AS LOGISTICS PARK, SURVEY NO. 139-157/2, DURAINALLUR VILLAGE, PUDUVOYAL POST, PONNERI TALUK, THIRUVALLUR, TAMIL NADU 601206 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('MAA5-VIRUGAMBAKKAM, CHENNAI', 'ETRADE MARKETING PRIVATE LIMITED CENTRAL WAREHOUSE, NO. 1, ARCOT ROAD, VIRUGAMBAKKAM, CHENNAI, TAMIL NADU 600092 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('CJB1-COIMBATORE, TAMIL NADU', 'ETRADE MARKETING PRIVATE LIMITED CHETTIPALAYAM, ORATAKUPPAI VILLAGE, PALLADAM MAIN ROAD, COIMBATORE, TAMIL NADU 641201 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('HYD3-SHAMSHABAD, HYDERABAD', 'ETRADE MARKETING PRIVATE LIMITED SURVEY NO. 99/1, MAMIDIPALLY VILLAGE, SHAMSHABAD, HYDERABAD, TELANGANA 500108 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('HYD7-KOTTUR, TELANGANA', 'ETRADE MARKETING PRIVATE LIMITED SY. NOS. 241-244, 275-284, PENJERLA VILLAGE, KOTTUR MANDAL, MAHABUBNAGAR, HYDERABAD REGION, TELANGANA 509228 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('HYD8-SHAMSHABAD, HYDERABAD', 'ETRADE MARKETING PRIVATE LIMITED GMR AIRPORT CITY, SURVEY NO. 99/1, MAMIDIPALLY VILLAGE, SHAMSHABAD, HYDERABAD, TELANGANA 500108 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('CCX1-PANCHLA, HOWRAH', 'ETRADE MARKETING PRIVATE LIMITED NDR VANSHIL WAREHOUSE PARK LLP, RAGHUDEVPUR, PANCHLA, HOWRAH, WEST BENGAL 711322 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('CCX2-PANCHLA, HOWRAH', 'ETRADE MARKETING PRIVATE LIMITED GANESH COMPLEX, PANCHLA, HOWRAH, WEST BENGAL 711322 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('LKO1-LUCKNOW, UTTAR PRADESH', 'ETRADE MARKETING PRIVATE LIMITED KHASRA NO. 472 AND OTHERS, VILLAGE BHUKAPUR, TEHSIL SAROJINI NAGAR, LUCKNOW, UTTAR PRADESH 226401 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('JAI1-BAGRU, JAIPUR', 'ETRADE MARKETING PRIVATE LIMITED BAGRU INDUSTRIAL AREA, JAIPUR, RAJASTHAN 303007 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('BBI1-BHUBANESWAR, ODISHA', 'ETRADE MARKETING PRIVATE LIMITED IDCO INDUSTRIAL ESTATE, PLOT NO. 920 (P) / 922/2815 (P), GIRINGAPUT, PS CHANDAKA, BHUBANESWAR, KHORDHA, ODISHA 752054 INDIA', 'ETRADE INDIA', 'ETRADE INDIA'),
  ('KARNAL-HQ, HARYANA', 'ETRADE MARKETING PRIVATE LIMITED SCO-205, SECOND FLOOR, SECTOR-12, URBAN ESTATE, KARNAL, HARYANA 132001 INDIA', 'ETRADE INDIA', 'ETRADE INDIA')
on conflict (code) do nothing;

notify pgrst, 'reload schema';


-- === 09_slave_active_status.sql ===
-- 09  Slave SKU Active / Deactive status
-- NAYE ya PURANE Supabase project ke SQL Editor me chalayein. Dobara chalana safe hai.

alter table public.amz_slaves add column if not exists is_active boolean not null default true;

create or replace function public.amz_slave_json_(r public.amz_slaves)
returns jsonb language sql stable as $$
  select jsonb_build_object('sku', r.sku, 'parentSku', r.parent_sku, 'asin', r.asin, 'color', r.color, 'title', r.title,
    'mrp', r.mrp, 'sp', r.sp, 'customImage', r.image, 'custom', r.custom, 'active', r.is_active, 'sortNo', r.sort_no, 'rev', r.rev,
    'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

create or replace function public.amz_slave_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'sku', 80));
  v_old_sku text := coalesce(nullif(upper(public.amz_txt_(p, 'oldSku', 80)), ''), v_sku);
  v_par text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_asin text := upper(replace(public.amz_txt_(p, 'asin', 40), ' ', ''));
  v_mrp numeric := public.amz_num_(p, 'mrp');
  v_sp numeric := public.amz_num_(p, 'sp');
  v_img text := nullif(p->>'customImage', '');
  v_active boolean := coalesce((p->>'active')::boolean, true);
  old public.amz_slaves; r public.amz_slaves; v_dup text;
begin
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  if v_asin = '' then return jsonb_build_object('success', false, 'error', 'ASIN_REQUIRED', 'key', v_sku); end if;
  if public.amz_txt_(p, 'title', 500) = '' then return jsonb_build_object('success', false, 'error', 'TITLE_REQUIRED', 'key', v_sku); end if;
  if v_mrp is null or v_sp is null or v_mrp <= 0 or v_sp <= 0 then return jsonb_build_object('success', false, 'error', 'BAD_PRICE', 'key', v_sku); end if;
  if v_sp > v_mrp then return jsonb_build_object('success', false, 'error', 'SP_ABOVE_MRP', 'key', v_sku); end if;
  if v_img is not null and (v_img !~ '^data:image/(jpeg|png|webp);base64,' or length(v_img) > 300000) then
    return jsonb_build_object('success', false, 'error', 'BAD_IMAGE', 'key', v_sku);
  end if;
  if not exists (select 1 from public.amz_parents where parent_sku = v_par) then
    return jsonb_build_object('success', false, 'error', 'NO_PARENT', 'key', v_par);
  end if;
  if p_new then
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    select * into old from public.amz_slaves where sku = v_sku for update;
    if found then return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku); end if;
    insert into public.amz_slaves (sku, parent_sku, asin, color, title, mrp, sp, image, custom, is_active, sort_no, created_by, updated_by)
    values (v_sku, v_par, v_asin, upper(public.amz_txt_(p, 'color', 60)), public.amz_txt_(p, 'title', 500), v_mrp, v_sp, v_img,
            public.amz_custom_(p->'custom'), v_active,
            coalesce((select max(sort_no) + 1 from public.amz_slaves where parent_sku = v_par), 0), c->>'name', c->>'name')
    returning * into r;
  else
    select * into old from public.amz_slaves where sku = v_old_sku for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_old_sku); end if;
    if p_rev is not null and old.rev <> p_rev then
      return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
    end if;
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_old_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    if v_sku <> v_old_sku and exists (select 1 from public.amz_slaves where sku = v_sku) then
      return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku);
    end if;
    update public.amz_slaves set sku = v_sku, parent_sku = v_par, asin = v_asin, color = upper(public.amz_txt_(p, 'color', 60)),
           title = public.amz_txt_(p, 'title', 500), mrp = v_mrp, sp = v_sp,
           image = case when p ? 'customImage' then v_img else image end,
           custom = public.amz_custom_(p->'custom'),
           is_active = case when p ? 'active' then v_active else is_active end,
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where sku = v_old_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) - 'image' end, to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

create or replace function public.amz_slave_toggle(p_token text, p_sku text, p_active boolean, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_sku text := upper(btrim(coalesce(p_sku, '')));
  old public.amz_slaves; r public.amz_slaves;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  select * into old from public.amz_slaves where sku = v_sku for update;
  if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_sku); end if;
  if p_rev is not null and old.rev <> p_rev then
    return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
  end if;
  update public.amz_slaves
     set is_active = coalesce(p_active, not is_active),
         rev = rev + 1, updated_by = c->>'name', updated_at = now()
   where sku = v_sku returning * into r;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, 'EDIT', to_jsonb(old) - 'image', to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

revoke all on function public.amz_slave_json_(public.amz_slaves) from public, anon, authenticated;
revoke all on function public.amz_slave_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;
revoke all on function public.amz_slave_toggle(text, text, boolean, int) from public;
grant execute on function public.amz_slave_toggle(text, text, boolean, int) to anon, authenticated;

notify pgrst, 'reload schema';


-- === 10_advanced_features.sql ===
-- 10  Advanced Features (Upgrades 1-7)
--   1. Multi-device sync for Admin Users, Role Matrix & WhatsApp/Make settings (amz_config 'app_settings')
--      + erp_app_session user:NAME attribution for amz_log
--   2. PO Status Workflow (PENDING / PACKING / READY / DISPATCHED), dispatch_info, packed_qty
--   3. Slave Cost Price (cost_price) for Margin / Loss alerts
--   4. Activity / Audit Log viewer RPC (amz_log_list)
-- NAYE ya PURANE Supabase project ke SQL Editor me chalayein. Dobara chalana safe hai.

-- 1. User attribution in no-login mode (passes user:USERNAME as p_token so amz_log records who made the edit)
create or replace function public.erp_app_session(p_token text, p_app text default null)
returns json language sql stable as $$
  select json_build_object('success', true, 'user', json_build_object(
    'id', '00000000-0000-0000-0000-000000000001',
    'name', coalesce(nullif(upper(btrim(case when p_token like 'user:%' then substr(p_token, 6) else '' end)), ''), 'ADMIN'),
    'primary_role', 'ADMIN_PIN',
    'roles', json_build_array('ADMIN_PIN')))
$$;
grant execute on function public.erp_app_session(text, text) to anon, authenticated;

-- 1b. Allow renaming Parent SKU in Edit Parent SKU form (cascades to amz_slaves.parent_sku)
create or replace function public.amz_parent_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_old_sku text := coalesce(nullif(upper(public.amz_txt_(p, 'oldParentSku', 60)), ''), v_sku);
  v_brand text := upper(public.amz_txt_(p, 'brand', 40));
  v_std int;
  old public.amz_parents; r public.amz_parents;
begin
  if v_sku = '' or v_sku ~ '\s' then return jsonb_build_object('success', false, 'error', 'BAD_PARENT_SKU'); end if;
  if v_brand = '' then return jsonb_build_object('success', false, 'error', 'BRAND_REQUIRED'); end if;
  begin v_std := (p->>'stdPackingQty')::int; exception when others then v_std := null; end;
  if v_std is null or v_std < 1 or v_std > 10000 then return jsonb_build_object('success', false, 'error', 'BAD_STD_QTY'); end if;
  select * into old from public.amz_parents where parent_sku = v_old_sku for update;
  if p_new and found then return jsonb_build_object('success', false, 'error', 'PARENT_EXISTS', 'key', v_sku); end if;
  if not p_new and not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_sku); end if;
  if not p_new and p_rev is not null and old.rev <> p_rev then
    return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_parent_json_(old));
  end if;
  if not p_new and v_sku <> v_old_sku and exists (select 1 from public.amz_parents where parent_sku = v_sku) then
    return jsonb_build_object('success', false, 'error', 'PARENT_EXISTS', 'key', v_sku);
  end if;
  if p_new then
    insert into public.amz_parents (parent_sku, brand, hsn, std_packing_qty, slave_packing_type, slave_packing, outer_box, size, wt, parent_asin, custom, created_by, updated_by)
    values (v_sku, v_brand, public.amz_txt_(p, 'hsn', 12), v_std, upper(public.amz_txt_(p, 'slavePackingType', 30)), public.amz_txt_(p, 'slavePacking', 40),
            public.amz_txt_(p, 'outerBox', 40), public.amz_txt_(p, 'size', 40), public.amz_txt_(p, 'wt', 20), upper(public.amz_txt_(p, 'parentAsin', 40)),
            public.amz_custom_(p->'custom'), c->>'name', c->>'name')
    returning * into r;
  else
    update public.amz_parents set parent_sku = v_sku, brand = v_brand, hsn = public.amz_txt_(p, 'hsn', 12), std_packing_qty = v_std,
           slave_packing_type = upper(public.amz_txt_(p, 'slavePackingType', 30)), slave_packing = public.amz_txt_(p, 'slavePacking', 40),
           outer_box = public.amz_txt_(p, 'outerBox', 40), size = public.amz_txt_(p, 'size', 40), wt = public.amz_txt_(p, 'wt', 20),
           parent_asin = upper(public.amz_txt_(p, 'parentAsin', 40)), custom = public.amz_custom_(p->'custom'),
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where parent_sku = v_old_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'PARENT', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_parent_json_(r));
end $$;

-- 2. Slave Cost Price
alter table public.amz_slaves add column if not exists cost_price numeric(12,2) not null default 0 check (cost_price >= 0);

create or replace function public.amz_slave_json_(r public.amz_slaves)
returns jsonb language sql stable as $$
  select jsonb_build_object('sku', r.sku, 'parentSku', r.parent_sku, 'asin', r.asin, 'color', r.color, 'title', r.title,
    'mrp', r.mrp, 'sp', r.sp, 'costPrice', r.cost_price, 'customImage', r.image, 'custom', r.custom, 'active', r.is_active,
    'sortNo', r.sort_no, 'rev', r.rev, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

create or replace function public.amz_slave_put_(c jsonb, p jsonb, p_new boolean, p_rev int)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_sku text := upper(public.amz_txt_(p, 'sku', 80));
  v_old_sku text := coalesce(nullif(upper(public.amz_txt_(p, 'oldSku', 80)), ''), v_sku);
  v_par text := upper(public.amz_txt_(p, 'parentSku', 60));
  v_asin text := upper(replace(public.amz_txt_(p, 'asin', 40), ' ', ''));
  v_mrp numeric := public.amz_num_(p, 'mrp');
  v_sp numeric := public.amz_num_(p, 'sp');
  v_cost numeric := coalesce(public.amz_num_(p, 'costPrice'), 0);
  v_img text := nullif(p->>'customImage', '');
  v_active boolean := coalesce((p->>'active')::boolean, true);
  old public.amz_slaves; r public.amz_slaves; v_dup text;
begin
  if v_sku = '' then return jsonb_build_object('success', false, 'error', 'SKU_REQUIRED'); end if;
  if v_asin = '' then return jsonb_build_object('success', false, 'error', 'ASIN_REQUIRED', 'key', v_sku); end if;
  if public.amz_txt_(p, 'title', 500) = '' then return jsonb_build_object('success', false, 'error', 'TITLE_REQUIRED', 'key', v_sku); end if;
  if v_mrp is null or v_sp is null or v_mrp <= 0 or v_sp <= 0 then return jsonb_build_object('success', false, 'error', 'BAD_PRICE', 'key', v_sku); end if;
  if v_sp > v_mrp then return jsonb_build_object('success', false, 'error', 'SP_ABOVE_MRP', 'key', v_sku); end if;
  if v_cost < 0 then return jsonb_build_object('success', false, 'error', 'BAD_PRICE', 'key', v_sku); end if;
  if v_img is not null and (v_img !~ '^data:image/(jpeg|png|webp);base64,' or length(v_img) > 300000) then
    return jsonb_build_object('success', false, 'error', 'BAD_IMAGE', 'key', v_sku);
  end if;
  if not exists (select 1 from public.amz_parents where parent_sku = v_par) then
    return jsonb_build_object('success', false, 'error', 'NO_PARENT', 'key', v_par);
  end if;
  if p_new then
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    select * into old from public.amz_slaves where sku = v_sku for update;
    if found then return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku); end if;
    insert into public.amz_slaves (sku, parent_sku, asin, color, title, mrp, sp, cost_price, image, custom, is_active, sort_no, created_by, updated_by)
    values (v_sku, v_par, v_asin, upper(public.amz_txt_(p, 'color', 60)), public.amz_txt_(p, 'title', 500), v_mrp, v_sp, v_cost, v_img,
            public.amz_custom_(p->'custom'), v_active,
            coalesce((select max(sort_no) + 1 from public.amz_slaves where parent_sku = v_par), 0), c->>'name', c->>'name')
    returning * into r;
  else
    select * into old from public.amz_slaves where sku = v_old_sku for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND', 'key', v_old_sku); end if;
    if p_rev is not null and old.rev <> p_rev then
      return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_slave_json_(old));
    end if;
    select sku into v_dup from public.amz_slaves where upper(asin) = v_asin and sku <> v_old_sku limit 1;
    if v_dup is not null then return jsonb_build_object('success', false, 'error', 'ASIN_EXISTS', 'key', v_asin, 'other', v_dup); end if;
    if v_sku <> v_old_sku and exists (select 1 from public.amz_slaves where sku = v_sku) then
      return jsonb_build_object('success', false, 'error', 'SKU_EXISTS', 'key', v_sku);
    end if;
    update public.amz_slaves set sku = v_sku, parent_sku = v_par, asin = v_asin, color = upper(public.amz_txt_(p, 'color', 60)),
           title = public.amz_txt_(p, 'title', 500), mrp = v_mrp, sp = v_sp,
           cost_price = case when p ? 'costPrice' then v_cost else cost_price end,
           image = case when p ? 'customImage' then v_img else image end,
           custom = public.amz_custom_(p->'custom'),
           is_active = case when p ? 'active' then v_active else is_active end,
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where sku = v_old_sku returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'SLAVE', v_sku, case when p_new then 'ADD' else 'EDIT' end,
          case when p_new then null else to_jsonb(old) - 'image' end, to_jsonb(r) - 'image');
  return jsonb_build_object('success', true, 'row', public.amz_slave_json_(r));
end $$;

-- 3. PO Status Workflow, Dispatch Info, Packed Quantities, PO Sequence
alter table public.amz_orders add column if not exists status text not null default 'PENDING';
alter table public.amz_orders add column if not exists dispatch_info jsonb not null default '{}'::jsonb;
alter table public.amz_orders add column if not exists packed_qty jsonb not null default '{}'::jsonb;
alter table public.amz_orders add column if not exists po_sequence text not null default '';

create or replace function public.amz_order_json_(r public.amz_orders)
returns jsonb language sql stable as $$
  select jsonb_build_object('id', r.id, 'poSequence', r.po_sequence, 'poNumber', r.po_no, 'shipToCode', r.ship_to_code, 'shippingAddress', r.shipping_address,
    'packingDate', r.packing_date, 'dispatchDate', r.dispatch_date, 'checkInDate', r.check_in, 'remarks', r.remarks,
    'items', r.items, 'loosePlan', r.loose_plan, 'confirmed', r.confirmed, 'token', r.token_no, 'demandedAddress', r.demanded_address,
    'status', r.status, 'dispatchInfo', r.dispatch_info, 'packedQty', r.packed_qty,
    'rev', r.rev, 'createdBy', r.created_by, 'createdAt', r.created_at, 'updatedBy', r.updated_by, 'updatedAt', r.updated_at)
$$;

create or replace function public.amz_order_save(p_token text, p_row jsonb, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_id uuid; v_po text := upper(replace(public.amz_txt_(p_row, 'poNumber', 40), ' ', ''));
  v_seq text := upper(public.amz_txt_(p_row, 'poSequence', 40));
  it jsonb; v_items jsonb := '[]'::jsonb; v_qty int; s record; old public.amz_orders; r public.amz_orders;
  v_pd date; v_dd date; v_plan jsonb; v_conf boolean; v_dem text; v_token text; v_n int;
  v_status text; v_dinfo jsonb; v_packed jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  begin v_id := nullif(p_row->>'id', '')::uuid; exception when others then v_id := null; end;
  if v_id is not null then
    select * into old from public.amz_orders where id = v_id and deleted_at is null for update;
    if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  end if;
  v_conf := coalesce((p_row->>'confirmed') = 'true', old.confirmed, true);
  if p_row->>'confirmed' = 'false' then v_conf := false; end if;
  if v_id is not null and old.confirmed and not v_conf then return jsonb_build_object('success', false, 'error', 'ALREADY_CONFIRMED'); end if;
  v_dem := case when v_id is not null and not (p_row ? 'demandedAddress') then old.demanded_address else upper(public.amz_txt_(p_row, 'demandedAddress', 400)) end;
  v_token := old.token_no;
  if v_conf then
    if v_po = '' then return jsonb_build_object('success', false, 'error', 'PO_REQUIRED'); end if;
    if v_po like 'TKN-%' then return jsonb_build_object('success', false, 'error', 'TOKEN_AS_PO'); end if;
  elsif coalesce(v_dem, '') = '' then
    return jsonb_build_object('success', false, 'error', 'DEMANDED_REQUIRED');
  end if;
  begin v_pd := nullif(p_row->>'packingDate', '')::date; v_dd := nullif(p_row->>'dispatchDate', '')::date;
  exception when others then return jsonb_build_object('success', false, 'error', 'BAD_DATE'); end;
  if v_pd is not null and v_dd is not null and v_dd < v_pd then return jsonb_build_object('success', false, 'error', 'DISPATCH_BEFORE_PACKING'); end if;
  for it in select * from jsonb_array_elements(case when jsonb_typeof(p_row->'items') = 'array' then p_row->'items' else '[]'::jsonb end) loop
    begin v_qty := (it->>'qty')::int; exception when others then v_qty := 0; end;
    if coalesce(v_qty, 0) <= 0 then continue; end if;
    if v_qty > 100000 then return jsonb_build_object('success', false, 'error', 'BAD_QTY', 'key', it->>'sku'); end if;
    select sl.sku, sl.asin, sl.color, sl.title, sl.mrp, sl.sp, sl.custom, p.parent_sku, p.brand, p.hsn, p.std_packing_qty, p.slave_packing_type,
           p.slave_packing, p.outer_box, p.size
      into s from public.amz_slaves sl join public.amz_parents p on p.parent_sku = sl.parent_sku where sl.sku = upper(btrim(it->>'sku'));
    if not found then return jsonb_build_object('success', false, 'error', 'NO_SKU', 'key', it->>'sku'); end if;
    v_items := v_items || jsonb_build_object('parentSku', s.parent_sku, 'sku', s.sku, 'asin', s.asin, 'brand', s.brand, 'title', s.title,
      'color', s.color, 'mrp', s.mrp, 'sp', s.sp, 'stdPackingQty', s.std_packing_qty, 'slavePackingType', s.slave_packing_type,
      'slavePacking', s.slave_packing, 'outerBox', s.outer_box, 'hsn', s.hsn, 'size', s.size, 'custom', s.custom, 'qty', v_qty);
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('success', false, 'error', 'NO_ITEMS'); end if;
  v_plan := case when p_row ? 'loosePlan' then p_row->'loosePlan' else (select loose_plan from public.amz_orders where id = v_id) end;
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) into v_plan
    from jsonb_each(case when jsonb_typeof(v_plan) = 'object' then v_plan else '{}'::jsonb end) e
   where e.value in ('"SEPARATE"'::jsonb, '"FILL"'::jsonb, '"EVEN"'::jsonb, '"MIX"'::jsonb)
     and exists (select 1 from jsonb_array_elements(v_items) i where i->>'parentSku' = e.key);
  v_status := upper(btrim(coalesce(nullif(p_row->>'status', ''), old.status, 'PENDING')));
  if v_status not in ('PENDING', 'PACKING', 'READY', 'DISPATCHED') then v_status := 'PENDING'; end if;
  v_dinfo := case when p_row ? 'dispatchInfo' and jsonb_typeof(p_row->'dispatchInfo') = 'object' then p_row->'dispatchInfo' else coalesce(old.dispatch_info, '{}'::jsonb) end;
  v_packed := case when p_row ? 'packedQty' and jsonb_typeof(p_row->'packedQty') = 'object' then p_row->'packedQty' else coalesce(old.packed_qty, '{}'::jsonb) end;
  if v_conf and exists (select 1 from public.amz_orders where upper(po_no) = v_po and deleted_at is null and id is distinct from v_id) then
    return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
  end if;
  if not v_conf then
    if v_token is null then
      insert into public.amz_counter (name, last) values ('PO_TOKEN', 1)
        on conflict (name) do update set last = public.amz_counter.last + 1 returning last into v_n;
      v_token := public.amz_token_fmt_(v_n);
    end if;
    v_po := v_token;
  end if;
  if v_id is not null then
    if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_order_json_(old)); end if;
    update public.amz_orders set po_sequence = case when p_row ? 'poSequence' then v_seq else coalesce(old.po_sequence, '') end,
           po_no = v_po, ship_to_code = upper(public.amz_txt_(p_row, 'shipToCode', 60)),
           shipping_address = upper(public.amz_txt_(p_row, 'shippingAddress', 400)), packing_date = v_pd, dispatch_date = v_dd,
           check_in = public.amz_txt_(p_row, 'checkInDate', 20), remarks = public.amz_txt_(p_row, 'remarks', 400), items = v_items,
           loose_plan = v_plan, confirmed = v_conf, token_no = v_token, demanded_address = coalesce(v_dem, ''),
           status = v_status, dispatch_info = v_dinfo, packed_qty = v_packed,
           rev = rev + 1, updated_by = c->>'name', updated_at = now()
     where id = v_id returning * into r;
  else
    insert into public.amz_orders (po_sequence, po_no, ship_to_code, shipping_address, packing_date, dispatch_date, check_in, remarks, items, loose_plan, confirmed, token_no, demanded_address, status, dispatch_info, packed_qty, created_by, updated_by)
    values (coalesce(v_seq, ''), v_po, upper(public.amz_txt_(p_row, 'shipToCode', 60)), upper(public.amz_txt_(p_row, 'shippingAddress', 400)), v_pd, v_dd,
            public.amz_txt_(p_row, 'checkInDate', 20), public.amz_txt_(p_row, 'remarks', 400), v_items, v_plan, v_conf, v_token, coalesce(v_dem, ''), v_status, v_dinfo, v_packed, c->>'name', c->>'name')
    returning * into r;
  end if;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'ORDER', v_po, case when v_id is null then 'ADD' else 'EDIT' end,
          case when v_id is null then null else to_jsonb(old) end, to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_order_json_(r));
exception when unique_violation then
  return jsonb_build_object('success', false, 'error', 'PO_EXISTS', 'key', v_po);
end $$;

create or replace function public.amz_order_workflow(p_token text, p_id uuid, p_status text default null, p_dispatch jsonb default null, p_packed jsonb default null, p_rev int default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  old public.amz_orders; r public.amz_orders;
  v_status text; v_dinfo jsonb; v_packed jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  select * into old from public.amz_orders where id = p_id and deleted_at is null for update;
  if not found then return jsonb_build_object('success', false, 'error', 'NOT_FOUND'); end if;
  if p_rev is not null and old.rev <> p_rev then return jsonb_build_object('success', false, 'error', 'CONFLICT', 'row', public.amz_order_json_(old)); end if;
  v_status := case when p_status is not null and upper(btrim(p_status)) in ('PENDING', 'PACKING', 'READY', 'DISPATCHED') then upper(btrim(p_status)) else old.status end;
  v_dinfo := case when p_dispatch is not null and jsonb_typeof(p_dispatch) = 'object' then p_dispatch else old.dispatch_info end;
  v_packed := case when p_packed is not null and jsonb_typeof(p_packed) = 'object' then p_packed else old.packed_qty end;
  update public.amz_orders set status = v_status, dispatch_info = v_dinfo, packed_qty = v_packed, rev = rev + 1, updated_by = c->>'name', updated_at = now()
   where id = p_id returning * into r;
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after)
  values (c->>'name', c->>'uid', 'ORDER', r.po_no, 'EDIT', to_jsonb(old), to_jsonb(r));
  return jsonb_build_object('success', true, 'row', public.amz_order_json_(r));
end $$;

-- 4. Multi-device appSettings (Admin Users, Role Matrix, WhatsApp Contacts, Make Webhook URL)
create or replace function public.amz_load(p_token text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token);
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  return jsonb_build_object('success', true,
    'me', jsonb_build_object('name', c->>'name', 'admin', (c->>'admin')::boolean),
    'catalog', coalesce((select jsonb_agg(public.amz_parent_json_(p) || jsonb_build_object('slaves',
        coalesce((select jsonb_agg(public.amz_slave_json_(s) order by s.sort_no, s.sku) from public.amz_slaves s where s.parent_sku = p.parent_sku), '[]'::jsonb))
        order by p.created_at, p.parent_sku) from public.amz_parents p), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(public.amz_order_json_(o) order by o.created_at desc) from public.amz_orders o where o.deleted_at is null), '[]'::jsonb),
    'customFields', coalesce((select value from public.amz_config where key = 'custom_fields'), '{"parent":[],"slave":[]}'::jsonb),
    'appSettings', (select value from public.amz_config where key = 'app_settings'));
end $$;

create or replace function public.amz_app_settings_save(p_token text, p_settings jsonb)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare c jsonb := public.amz_ctx_(p_token); o jsonb;
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  if not coalesce((c->>'admin')::boolean, false) then return jsonb_build_object('success', false, 'error', 'ADMIN_ONLY'); end if;
  if p_settings is null or jsonb_typeof(p_settings) <> 'object' then return jsonb_build_object('success', false, 'error', 'BAD_DATA'); end if;
  if length(p_settings::text) > 500000 then return jsonb_build_object('success', false, 'error', 'TOO_BIG'); end if;
  select value into o from public.amz_config where key = 'app_settings';
  insert into public.amz_config (key, value, updated_by) values ('app_settings', p_settings, c->>'name')
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  insert into public.amz_log (by_name, by_id, kind, key, action, before, after) values (c->>'name', c->>'uid', 'CONFIG', 'app_settings', 'EDIT', o, p_settings);
  return jsonb_build_object('success', true, 'appSettings', p_settings);
end $$;

-- 5. Activity / Audit Log viewer
create or replace function public.amz_log_list(p_token text, p_limit int default 120, p_kind text default null)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  c jsonb := public.amz_ctx_(p_token);
  v_lim int := least(200, greatest(1, coalesce(p_limit, 120)));
  v_kind text := nullif(upper(btrim(coalesce(p_kind, ''))), '');
begin
  if not coalesce((c->>'ok')::boolean, false) then return jsonb_build_object('success', false, 'error', c->>'error'); end if;
  return jsonb_build_object('success', true, 'rows', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', x.id, 'at', x.at, 'by', x.by_name, 'kind', x.kind, 'key', x.key, 'action', x.action,
      'before', x.before, 'after', x.after
    ) order by x.id desc)
    from (
      select l.id, l.at, l.by_name, l.kind, l.key, l.action, l.before, l.after
        from public.amz_log l
       where (v_kind is null or l.kind = v_kind)
       order by l.id desc
       limit v_lim
    ) x
  ), '[]'::jsonb));
end $$;

revoke all on function public.amz_slave_json_(public.amz_slaves) from public, anon, authenticated;
revoke all on function public.amz_slave_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;
revoke all on function public.amz_parent_put_(jsonb, jsonb, boolean, int) from public, anon, authenticated;
revoke all on function public.amz_order_json_(public.amz_orders) from public, anon, authenticated;
revoke all on function public.amz_order_save(text, jsonb, int) from public;
revoke all on function public.amz_order_workflow(text, uuid, text, jsonb, jsonb, int) from public;
revoke all on function public.amz_load(text) from public;
revoke all on function public.amz_app_settings_save(text, jsonb) from public;
revoke all on function public.amz_log_list(text, int, text) from public;

grant execute on function public.amz_order_save(text, jsonb, int) to anon, authenticated;
grant execute on function public.amz_order_workflow(text, uuid, text, jsonb, jsonb, int) to anon, authenticated;
grant execute on function public.amz_load(text) to anon, authenticated;
grant execute on function public.amz_app_settings_save(text, jsonb) to anon, authenticated;
grant execute on function public.amz_log_list(text, int, text) to anon, authenticated;

notify pgrst, 'reload schema';
