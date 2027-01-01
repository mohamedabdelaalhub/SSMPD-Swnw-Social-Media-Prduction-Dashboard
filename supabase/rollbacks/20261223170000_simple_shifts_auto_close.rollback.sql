-- Rollback of 20261223170000_simple_shifts_auto_close.sql. Stop the job first (bottom of supabase/ops/20261223_simple_shifts_auto_close_job.sql).
-- It refuses while a shift closed without a count is still waiting for one: its follow-up would lose its name. Shifts already closed stay closed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.uncounted_closes') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.uncounted_closes where settled_at is null) then raise exception 'فيه وردية لسه من غير عدّ — تتعدّ الأول'; end if;
end $$;
drop trigger zz_uncounted_review_guard on clinic_finance.shifts;
drop function clinic_finance.uncounted_review_guard();
drop function public.clinic_finance_hand_in(text, jsonb, uuid);
alter function clinic_finance.clinic_finance_hand_in_before_late(text, jsonb, uuid) set schema public;
alter function public.clinic_finance_hand_in_before_late(text, jsonb, uuid) rename to clinic_finance_hand_in;
revoke all on function public.clinic_finance_hand_in(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_hand_in(text, jsonb, uuid) to authenticated;
drop function clinic_finance.hand_in_late(jsonb, uuid);
create or replace function public.clinic_finance_shift_ensure(p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v uuid; drawers uuid[];
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  if not coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) then return jsonb_build_object('enabled', false); end if;
  perform clinic_finance.lock_day();   -- the same lock every opening takes: two tabs paying together get ONE shift
  select id into v from clinic_finance.shifts where cashier_id = me and status = 'open' and ended_at is null and not is_main order by opened_at desc limit 1;
  if v is not null then return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', false); end if;
  select array_agg(r.id) into drawers from clinic_finance.registers r where r.assigned_to = me and r.operation_mode <> 'pay' and clinic_finance.hand_in_drawer(r.id);
  if drawers is null then
    raise exception 'مفيش درج متسجّل باسمك، والكاش والفيزا محتاجين درج. كلّم الحسابات يجهّزلك درج.' using hint = 'no_drawer';
  elsif array_length(drawers, 1) > 1 then
    raise exception 'فيه أكتر من درج باسمك. افتح ورديتك على الدرج اللي هتشتغل عليه، وبعدين سجّل الدفعة.' using hint = 'many_drawers';
  end if;
  v := public.clinic_booking_shift('open', jsonb_build_object('register_id', drawers[1]), p_token);
  -- the same token again after that shift has closed must not hand back a closed shift
  if not exists (select 1 from clinic_finance.shifts where id = v and status = 'open' and ended_at is null) then raise exception 'ورديتك اتقفلت. جرّب تاني.' using hint = 'retry'; end if;
  insert into clinic_finance.audit(actor, action, entity_id) values (me, 'reception_shift_auto_open', v);
  return jsonb_build_object('enabled', true, 'shift_id', v, 'opened', true);
end $$;
revoke all on function public.clinic_finance_shift_ensure(uuid) from public, anon;
grant execute on function public.clinic_finance_shift_ensure(uuid) to authenticated;
drop function clinic_finance.simple_shift_auto_close_run();
drop function clinic_finance.simple_shift_auto_close(uuid);
alter table clinic_finance.simple_shift_settings drop column auto_close_ran_at;
drop table clinic_finance.uncounted_closes;
drop table clinic_finance.auto_close_blocked;
notify pgrst, 'reload schema';
commit;
