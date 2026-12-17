-- «اقفل ورديتك» after the cash was already handed over (owner bug 2026-12-18, Mazen; owner rule «اللي سلّم ما يتسألش تاني»).
-- public.clinic_reception_shift_reminder() looked only at the RECEPTION shift (clinic_reception.shifts 'open'); Mazen's linked FINANCE
-- shift was already ended (submitted, handed to the main) but the reception row stayed 'open', so the home dialog kept saying
-- «إنت بصمت انصراف وورديتك لسه مفتوحة … تسليم», and «تسليم» then answered «لازم تكون فاتح وردية تحصيل» (correct: nothing to hand).
-- ONE place patched (exact anchor counted once, previous body saved): when the open reception shift's linked finance shift has ended
-- (ended_at set or status not 'open'):
--   * a handover from it still waiting  → state 'handed' + receiver (a colleague's name, or «الخزينة الرئيسية») — no «تسليم», no popup;
--   * nothing waiting (received)        → state 'hidden'.
-- Rollback: supabase/rollbacks/20261218120000_shift_reminder_handed.rollback.sql
begin;

do $$ declare d text := pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure);
  a text := $a$select sh.opened_at into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found then$a$;
begin
  if to_regclass('clinic_reception.shift_reminder_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر الوردية في clinic_reception_shift_reminder اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.shift_reminder_saved_defs(name text primary key, def text not null);
alter table clinic_reception.shift_reminder_saved_defs enable row level security;
revoke all on clinic_reception.shift_reminder_saved_defs from public, anon, authenticated;
insert into clinic_reception.shift_reminder_saved_defs values ('clinic_reception_shift_reminder', pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure));

do $$ declare d text := pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure);
  a text := $a$select sh.opened_at into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found then$a$;
  b text := $b$select sh.opened_at, sh.finance_shift_id into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found and s.finance_shift_id is not null and exists (select 1 from clinic_finance.shifts fs where fs.id = s.finance_shift_id and (fs.ended_at is not null or fs.status <> 'open')) then
    -- handed over (owner rule «اللي سلّم ما يتسألش تاني»): only «مستنية استلام …» while the receiver hasn't confirmed, then nothing
    return coalesce(
      (select jsonb_build_object('show', false, 'state', 'handed', 'receiver', coalesce(a2.name, 'زميلك'), 'amount', h.amount, 'at', h.created_at)
         from clinic_finance.peer_handovers h join clinic_finance.shifts t on t.id = h.to_shift left join public.admins a2 on a2.id = t.cashier_id
        where h.from_shift = s.finance_shift_id and h.status = 'pending' order by h.created_at desc limit 1),
      (select jsonb_build_object('show', false, 'state', 'handed', 'receiver', 'الخزينة الرئيسية', 'amount', tt.amount, 'at', tt.created_at)
         from clinic_finance.treasury_transfers tt where tt.from_shift = s.finance_shift_id and tt.status = 'pending' order by tt.created_at desc limit 1),
      jsonb_build_object('show', false, 'state', 'hidden', 'why', 'handed'));
  end if;
  if found then$b$;
begin
  execute replace(d, a, b);
end $$;

commit;
