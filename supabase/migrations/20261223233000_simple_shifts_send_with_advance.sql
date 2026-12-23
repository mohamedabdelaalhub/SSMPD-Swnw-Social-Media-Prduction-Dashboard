-- Simple shifts, step 11 (owner 2026-12-23 «موافق على التلاتة»): «سلّمت الفلوس» closes the shift even while its cashier holds pre-service cash.
-- That cash («تحصيل قبل إجراء الخدمة») stays on their name, exactly as after the 04:00 close of 20261223220000: it is in no drawer and no ledger account, it is
-- never part of what the receiver gets, and it later becomes a receipt on the next shift, goes back to the patient, or is handed to a colleague.
-- One function changes: the 'send' part of clinic_finance_hand_in names this one shift to pre_service_shift_guard() while it closes it, then takes the name back.
-- The rule of 2026-12-14 is untouched everywhere else: today's close and ending a shift are still refused while the cash is in hand, and with the switch OFF 'send' itself is refused.
-- No hold, count or entry is changed by this file. The body is patched at two anchors, each found exactly once, otherwise nothing is applied; the old one is in clinic_finance.send_advance_saved_defs.
-- Rollback: supabase/rollbacks/20261223233000_simple_shifts_send_with_advance.rollback.sql — live dry-run: tests/simple-shifts-send-advance-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.send_advance_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.advance_saved_defs') is null or position('clinic_finance.auto_close_shift' in pg_get_functiondef('clinic_reception.pre_service_shift_guard()'::regprocedure)) = 0 then
    raise exception 'طبّق ملف قفل 4 الفجر مع كاش قبل الخدمة (20261223220000) الأول'; end if;
end $$;

create table clinic_finance.send_advance_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.send_advance_saved_defs enable row level security;
revoke all on clinic_finance.send_advance_saved_defs from public, anon, authenticated;

do $$
declare x record; d text; n int; f constant text := 'clinic_finance.clinic_finance_hand_in_before_parts(text,jsonb,uuid)';
begin
  if to_regprocedure(f) is null then raise exception 'مش موجودة: %', f; end if;
  insert into clinic_finance.send_advance_saved_defs(sig, def) values (f, pg_get_functiondef(f::regprocedure));
  for x in select * from (values
    ($a$      update clinic_finance.shifts set ended_at = ended, end_counted = amt,$a$,
     $b$      perform set_config('clinic_finance.auto_close_shift', s.id::text, true);   -- 20261223233000: pre-service cash stays on the person's name
      update clinic_finance.shifts set ended_at = ended, end_counted = amt,$b$),
    ($a$      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_sent', h.id, jsonb_build_object($a$,
     $b$      perform set_config('clinic_finance.auto_close_shift', '', true);
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'hand_in_sent', h.id, jsonb_build_object('advance', clinic_reception.holds_of(me), $b$)) t(a, b)
  loop
    d := pg_get_functiondef(f::regprocedure); n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'anchor in % found % times (md5 %): the live body changed, nothing applied', f, n, md5(d); end if;
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
