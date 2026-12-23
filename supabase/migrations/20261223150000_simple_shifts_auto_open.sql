-- الورديات البسيطة 3/8 (owner 2026-12-23, main chat: «موافق، ابدأ بناء الورديات»): the shift opens by itself with the first cash or card payment.
--   public.clinic_finance_shift_ensure(token)  returns the caller's own open drawer shift, or opens one on the ONE drawer assigned to them,
--                                              through the existing public.clinic_booking_shift('open'). No payment function is touched.
--   clinic_reception.shift_guard_state()       wrapped by rename: while the switch is ON it never locks the desk («افتح وردية الخزينة الأول»).
-- OFF (the default) = today's behaviour. No drawer is created or reassigned. No ledger row is written here.
-- Needs 20261223120000. Rollback: supabase/rollbacks/20261223150000_simple_shifts_auto_open.rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.simple_shift_settings') is null then raise exception 'طبّق 20261223120000 الأول'; end if;
  if to_regprocedure('public.clinic_finance_shift_ensure(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.shift_guard_state()') is null then raise exception 'shift_guard_state مش موجودة'; end if;
end $$;

create function public.clinic_finance_shift_ensure(p_token uuid) returns jsonb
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

alter function clinic_reception.shift_guard_state() rename to shift_guard_state_before_simple;
create function clinic_reception.shift_guard_state() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g jsonb := clinic_reception.shift_guard_state_before_simple();
begin
  if coalesce((g->>'locked')::boolean, false) and coalesce((select enabled from clinic_finance.simple_shift_settings where id), false) then
    return g || jsonb_build_object('locked', false, 'why', 'simple_shifts');
  end if;
  return g;
end $$;
revoke all on function clinic_reception.shift_guard_state() from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
