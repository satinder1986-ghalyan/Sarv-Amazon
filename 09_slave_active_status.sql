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
