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
