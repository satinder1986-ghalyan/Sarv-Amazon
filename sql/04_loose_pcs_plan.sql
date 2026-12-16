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
