-- «شاشة الاستقبال الخفيفة», step 4: who works on the light screen. OFF for everyone: the list is empty until the owner names someone
-- (docs/ops/2026-12-24-light-screen-user.sql). A named user sees one button and moves between the old and the light screen himself, at once.
--   clinic_reception_light_screen()      → {"allowed": is he on the list, "on": which screen he left it on}
--   the day it opens for everyone (one row, light_screen_all) the same call answers {"allowed": false, "on": true} to all: the light screen without the
--   trial line, and nothing else on the screen moves
--   clinic_reception_light_screen(false) → back to the old screen (his own row only); (true) → the light one again
-- Display only: no price, booking, right or amount depends on it.
-- Rollback: supabase/rollbacks/20261223340000_reception_light_switch.rollback.sql — live dry-run: tests/reception-light-switch-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.light_screen_users') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_need(uuid,text,jsonb)') is null or to_regprocedure('public.clinic_reception_day(uuid,date,date)') is null then
    raise exception 'طبّق 20261223290000 و20261223300000 الأول'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.light_screen_users (
  admin_id uuid primary key references public.admins(id) on delete cascade,
  is_on boolean not null default true,
  note text not null check (length(btrim(note)) >= 3),
  added_at timestamptz not null default now(),
  changed_at timestamptz not null default now()
);
alter table clinic_reception.light_screen_users enable row level security;
revoke all on clinic_reception.light_screen_users from public, anon, authenticated;
create table clinic_reception.light_screen_all (
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  changed_at timestamptz not null default now()
);
alter table clinic_reception.light_screen_all enable row level security;
revoke all on clinic_reception.light_screen_all from public, anon, authenticated;
insert into clinic_reception.light_screen_all default values;

create function public.clinic_reception_light_screen(p_on boolean default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v boolean;
begin
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if (select t.is_on from clinic_reception.light_screen_all t where t.id) then return jsonb_build_object('allowed', false, 'on', true); end if;   -- open for everyone
  if p_on is not null then
    update clinic_reception.light_screen_users set is_on = p_on, changed_at = now() where admin_id = me returning is_on into v;
    if not found then raise exception 'الشاشة الخفيفة مش مفتوحة لحسابك' using errcode = '42501'; end if;
  else
    select u.is_on into v from clinic_reception.light_screen_users u where u.admin_id = me;
  end if;
  return jsonb_build_object('allowed', v is not null, 'on', coalesce(v, false));
end $$;
revoke all on function public.clinic_reception_light_screen(boolean) from public, anon;
grant execute on function public.clinic_reception_light_screen(boolean) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
