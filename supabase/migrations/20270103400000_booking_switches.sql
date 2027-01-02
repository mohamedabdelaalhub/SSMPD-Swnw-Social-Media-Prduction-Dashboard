-- «حجز موعد» الجديد: one place that says what is open for the person signed in (owner 2026-12-24, 2026-12-25; docs/owner-decisions/02-work-and-accounts/
-- 2026-12-24-booking-order-five-steps.md). Three switches, each on its own, every one OFF:
--   order      the five steps of «حجز موعد»                     → clinic_reception.booking_order_settings (this file)
--   documents  the entity's papers, asked for at the arrival     → 20270103410000_booking_documents
--   mix        the server refuses a wrong source / discount mix  → 20270103420000_booking_mix
-- Each one opens for the people named in only_users first ('{}' = nobody, null = everyone). For everybody else nothing changes, on the screen or on the server.
--   public.clinic_reception_booking_switches(workspace)                                                → {order, documents, mix} for the caller
--   …(workspace, 'order', '{"on": true, "only_users": ["<account id>"]}' | '{"on": true, "everyone": true}' | '{"on": false}')   super admin only
-- No existing function, table or row is changed.
-- Rollback: supabase/rollbacks/20270103400000_booking_switches.rollback.sql · Live dry-run: tests/booking-switches-live-rollback.sql
begin;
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
commit;
