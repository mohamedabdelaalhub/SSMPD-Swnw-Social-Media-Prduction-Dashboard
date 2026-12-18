-- Rollback of 20261218420000_owner_secret_drop_meta_app_secret.sql: back to ANTHROPIC_API_KEY only. Deletes the log rows of META_APP_SECRET
-- (fingerprints only) and the drop copy 'drop:META_APP_SECRET' from Vault; the server's own copy of the secret is not touched.
begin;
delete from public.owner_secret_drops where name = 'META_APP_SECRET';
delete from vault.secrets where name = 'drop:META_APP_SECRET';
alter table public.owner_secret_drops drop constraint if exists owner_secret_drops_name_check;
alter table public.owner_secret_drops add constraint owner_secret_drops_name_check check (name in ('ANTHROPIC_API_KEY'));
create or replace function public.owner_secret_drop(p_name text, p_value text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_val text := coalesce(p_value, '');
  v_vault text;
  v_sid uuid;
  v_fp text;
  v_at timestamptz := now();
begin
  if not public.is_super() then raise exception 'إدخال المفاتيح السرية للسوبر أدمن بس' using errcode = '42501'; end if;
  if v_name not in ('ANTHROPIC_API_KEY') then raise exception 'اسم المفتاح ده مش في القايمة المسموحة'; end if;
  if left(v_val, 7) <> 'sk-ant-' or length(v_val) not between 80 and 200 or v_val ~ '\s' then
    raise exception 'شكل المفتاح مش مظبوط: لازم يبدأ بـ sk-ant- وطوله من 80 لـ 200 حرف ومن غير مسافات'; end if;
  v_fp := left(encode(sha256(convert_to(v_val, 'UTF8')), 'hex'), 8);
  v_vault := 'drop:' || v_name;
  select s.id into v_sid from vault.secrets s where s.name = v_vault;
  if v_sid is null then
    perform vault.create_secret(v_val, v_vault, 'Owner key drop (dashboard). Main chat moves it to the server, then deletes it.');
  else
    perform vault.update_secret(v_sid, v_val);
  end if;
  insert into public.owner_secret_drops(name, fp, dropped_by, dropped_at) values (v_name, v_fp, public.my_admin_id(), v_at);
  return jsonb_build_object('ok', true, 'name', v_name, 'fp', v_fp, 'stored_at', v_at);
end $$;
revoke all on function public.owner_secret_drop(text, text) from public, anon;
grant execute on function public.owner_secret_drop(text, text) to authenticated;
notify pgrst, 'reload schema';
commit;
