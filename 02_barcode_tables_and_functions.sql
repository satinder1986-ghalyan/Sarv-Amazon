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
