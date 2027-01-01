-- LIVE dry-run of 20270103400000_booking_switches — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves. As postgres.
-- THROWAWAY staff only (@invalid.test). Nothing existing is locked for writing but the new table. Real rows are not read.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table bs_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table bs_ctx(k text primary key, v text) on commit drop;
create temp table bs_defs on commit drop as select p.oid, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f';
create function pg_temp.g(k text) returns text language sql as $f$ select v from bs_ctx where bs_ctx.k = $1 $f$;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into bs_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.sw(p_who text, p_action text default 'mine', p jsonb default '{}') returns jsonb language plpgsql as $f$
declare u text; v jsonb; home text := current_user; ws uuid := pg_temp.g('ws')::uuid; begin
  select user_id::text into u from public.admins where id = pg_temp.g(p_who)::uuid;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin v := public.clinic_reception_booking_switches(ws, p_action, p); exception when others then v := jsonb_build_object('error', sqlerrm, 'code', sqlstate); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
do $pre$
declare k text; u uuid; i uuid; begin
  insert into bs_ctx select 'ws', id from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  foreach k in array array['desk:reception:موظف تجربة أول', 'two:reception:موظف تجربة تاني', 'boss:general_manager:مدير تجربة أول', 'root:super_admin:مدير تجربة تاني', 'other:designer:موظف تجربة تالت', 'gone:reception:موظف تجربة موقوف'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'bs-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'bs-' || left(u::text, 8) || '@invalid.test', split_part(k, ':', 3), split_part(k, ':', 2), k not like 'gone%') returning id into i;
    insert into bs_ctx values (split_part(k, ':', 1), i);
  end loop;
  perform pg_temp.say(0, 'fixture ready', pg_temp.g('ws') is not null);
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'مكونات الاستقبال غير موجودة'; end if;
  if to_regclass('clinic_reception.booking_order_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.booking_order_settings(
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  only_users uuid[] default '{}',                            -- '{}' = nobody, null = everyone
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (not is_on or only_users is null or cardinality(only_users) > 0)
);
insert into clinic_reception.booking_order_settings default values;
alter table clinic_reception.booking_order_settings enable row level security;
revoke all on clinic_reception.booking_order_settings from public, anon, authenticated;

-- is the person signed in one of them? (an import has nobody signed in: only «everyone» covers it)
create function clinic_reception.booking_switch_mine(p_users uuid[]) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_users is null or coalesce(public.my_admin_id() = any(p_users), false) $$;
revoke all on function clinic_reception.booking_switch_mine(uuid[]) from public, anon, authenticated;

-- who a switch opens for, from what the owner sent. Never by silence: names, or «everyone» in so many words
create function clinic_reception.booking_switch_users(p jsonb) returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare u uuid[];
begin
  if p ? 'only_users' then
    if jsonb_typeof(p->'only_users') is distinct from 'array' or p->>'everyone' = 'true' then raise exception 'اختار موظف بالاسم أو «الكل»، مش الاتنين'; end if;
    begin select array_agg(distinct x::uuid) into u from jsonb_array_elements_text(p->'only_users') x; exception when invalid_text_representation then raise exception 'رقم الحساب غير صالح'; end;
    if u is null then raise exception 'اختار موظف واحد على الأقل'; end if;
    if (select count(*) from public.admins a where a.id = any(u) and a.active) <> cardinality(u) then raise exception 'فيه حساب مش موجود أو موقوف'; end if;
    return u;
  end if;
  if p->>'everyone' is distinct from 'true' then raise exception 'اختار موظف بالاسم أو «الكل»'; end if;
  return null;
end $$;
revoke all on function clinic_reception.booking_switch_users(jsonb) from public, anon, authenticated;

create function public.clinic_reception_booking_switches(p_workspace uuid, p_action text default 'mine', p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); u uuid[]; docs text := 'off'; mix text := 'off'; yes boolean;
begin
  me := clinic_reception.access(p_workspace, 'view');
  if p_action = 'mine' then
    if to_regprocedure('clinic_reception.booking_documents_shown(uuid)') is not null then execute 'select clinic_reception.booking_documents_shown($1)' into docs using p_workspace; end if;
    if to_regprocedure('clinic_reception.booking_mix_mode()') is not null then execute 'select clinic_reception.booking_mix_mode()' into mix; end if;
    return jsonb_build_object('order', (select s.is_on and clinic_reception.booking_switch_mine(s.only_users) from clinic_reception.booking_order_settings s),
      'documents', coalesce(docs, 'off'), 'mix', coalesce(mix, 'off'));
  elsif p_action = 'order' then
    if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
    if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
    if p ? 'on' then
      if p->>'on' not in ('true', 'false') then raise exception 'اختار: مفتوح أو مقفول'; end if;
      yes := (p->>'on')::boolean;
      u := case when yes then clinic_reception.booking_switch_users(p) else '{}'::uuid[] end;
      update clinic_reception.booking_order_settings set is_on = yes, only_users = u, updated_by = me, updated_at = now();
      insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'booking_order_setting', jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u)));
    end if;
    return (select jsonb_build_object('on', s.is_on, 'everyone', s.is_on and s.only_users is null, 'only_users', to_jsonb(s.only_users)) from clinic_reception.booking_order_settings s);
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_switches(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_switches(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare v jsonb; w jsonb; x jsonb; begin
  v := pg_temp.sw('desk'); perform pg_temp.say(1, 'after the file: the order is off for everyone', v->>'order' = 'false' and pg_temp.sw('root')->>'order' = 'false', v::text);
  perform pg_temp.say(1, 'somebody who cannot see the reception gets nothing', pg_temp.sw('other') ? 'error');
  v := pg_temp.sw('boss', 'order', '{"on": true, "everyone": true}'); perform pg_temp.say(2, 'only the super admin opens it', v->>'code' = '42501', v->>'error');
  v := pg_temp.sw('root', 'order', '{"on": true}'); w := pg_temp.sw('root', 'order', '{"on": true, "only_users": []}'); x := pg_temp.sw('root', 'order', jsonb_build_object('on', true, 'only_users', jsonb_build_array(pg_temp.g('gone'))));
  perform pg_temp.say(2, 'never by silence, never for an empty list or a stopped account', v->>'error' like '%الكل%' and w->>'error' like '%موظف%' and x->>'error' like '%موقوف%' and pg_temp.sw('desk')->>'order' = 'false', concat_ws(' / ', v->>'error', w->>'error', x->>'error'));
  v := pg_temp.sw('root', 'order', jsonb_build_object('on', true, 'only_users', jsonb_build_array(pg_temp.g('desk'))));
  perform pg_temp.say(3, 'one named person: on for him, off for everybody else, the super admin included', pg_temp.sw('desk')->>'order' = 'true' and pg_temp.sw('two')->>'order' = 'false' and pg_temp.sw('root')->>'order' = 'false' and v->>'everyone' = 'false', v::text);
  perform pg_temp.say(3, 'who opened it and for whom is written down', exists (select 1 from clinic_reception.audit where action = 'booking_order_setting' and actor_id = pg_temp.g('root')::uuid and detail->'only_users' ? pg_temp.g('desk')));
  v := pg_temp.sw('root', 'order', '{"on": true, "everyone": true}'); perform pg_temp.say(4, '«الكل»: on for everyone', pg_temp.sw('two')->>'order' = 'true' and v->>'everyone' = 'true', v::text);
  v := pg_temp.sw('root', 'order', '{"on": false}'); perform pg_temp.say(4, 'closed: off for everyone, the names are gone', pg_temp.sw('desk')->>'order' = 'false' and v->'only_users' = '[]', v::text);
  perform pg_temp.say(5, 'rights: the table and the inner functions are private, RLS and the wall are on',
    (select c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select') and not has_table_privilege('anon', c.oid, 'select') and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') from pg_class c where c.oid = 'clinic_reception.booking_order_settings'::regclass)
    and (select bool_and(not has_function_privilege('anon', p.oid, 'execute') and has_function_privilege('authenticated', p.oid, 'execute') = (p.pronamespace = 'public'::regnamespace)) from pg_proc p where p.proname ~ '^(clinic_reception_)?booking_switch'));
  perform pg_temp.say(5, 'no existing function changed', not exists (select 1 from bs_defs b join pg_proc p on p.oid = b.oid where md5(pg_get_functiondef(p.oid)) <> b.d or p.proacl::text is distinct from b.a));
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.booking_order_settings') is null then raise exception 'الملف مش مطبق'; end if;
  if to_regclass('clinic_reception.booking_documents') is not null or to_regclass('clinic_reception.booking_mix_settings') is not null then
    raise exception 'ارجع عن 20270103420000 و20270103410000 الأول'; end if;
end $$;
drop function public.clinic_reception_booking_switches(uuid, text, jsonb);
drop function clinic_reception.booking_switch_users(jsonb);
drop function clinic_reception.booking_switch_mine(uuid[]);
drop table clinic_reception.booking_order_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin perform pg_temp.say(6, 'the rollback leaves nothing', to_regclass('clinic_reception.booking_order_settings') is null and not exists (select 1 from pg_proc where proname ~ '^(clinic_reception_)?booking_switch')
  and not exists (select 1 from bs_defs b left join pg_proc p on p.oid = b.oid where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.d)); end $do$;
select n, case when ok then 'PASS' else 'FAIL' end result, chk, ok, detail from bs_out order by n, chk;
rollback;
