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
