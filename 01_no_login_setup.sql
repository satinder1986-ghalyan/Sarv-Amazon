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
