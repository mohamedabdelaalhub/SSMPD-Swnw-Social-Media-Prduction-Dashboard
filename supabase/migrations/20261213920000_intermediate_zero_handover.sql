-- Zero-collection handover to the INTERMEDIATE treasury (owner meeting 2026-12-13, relayed by main chat 9: «لما يكون مفيش تحصيل في
-- الوردية التسليم للخزينة الرئيسية إجباري — عايزهم يقدروا يسلّموا لخزينة مريم الوسيطة حتى لو التحصيل صفر»).
-- Today: a drawer hands its cash to Mariam's intermediate register through the PEER path (public.clinic_finance_peer_handover 'request',
-- base body clinic_finance.peer_handover_pre_main of 20261118160000). An end-of-shift count of 0 is refused there
-- ('مفيش كاش تسلّمه؛ اقفل الوردية عادي') and by peer_handovers CHECK (amount > 0), so the only zero path was the MAIN treasury end_shift.
-- Change (main-treasury path untouched; mid-shift handovers still need amount > 0):
--   1. peer_handovers CHECK → amount > 0 OR (amount = 0 AND end_of_shift).
--   2. peer_handover_pre_main (anchored in-place patches, old body saved for the exact rollback):
--      a. an end-of-shift total of 0 is accepted ONLY when the receiving shift is an active intermediate register
--         (clinic_finance.intermediate_register_of) AND the sender wrote a reason (5+ characters); anyone else → the same old refusal;
--      b. accept: the two 1119 entries are written only when amount > 0 → a zero handover moves no money. The rest is unchanged:
--         Mariam (the receiver, never the sender) must still press «استلمت» with 0; the ended sender shift is then submitted with
--         count 0 and a count difference (expected ≠ 0) opens a cash case for review — same as the main zero path; audit rows unchanged;
--      c. 'options' colleagues carry `intermediate` (true/false) so the screen can offer the zero handover to that register only.
-- Rollback: supabase/rollbacks/20261213920000_intermediate_zero_handover.rollback.sql — live dry-run: tests/intermediate-zero-handover-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null then
    raise exception 'طبّق التسليم بين الزملاء (20261118160000/20261122010000) والخزينة الوسيطة (20261206620000) الأول'; end if;
  if to_regclass('clinic_finance.zero_handover_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.zero_handover_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.zero_handover_saved_defs enable row level security;
revoke all on clinic_finance.zero_handover_saved_defs from public, anon, authenticated;

-- 1. the amount CHECK (found by its definition, not by name)
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_finance.peer_handovers'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) ~ '^CHECK \(\(amount > \(?0\)?(::numeric)?\)\)$';
  if c is null then raise exception 'peer_handovers amount check not found'; end if;
  insert into clinic_finance.zero_handover_saved_defs values ('constraint:' || c, pg_get_constraintdef((select oid from pg_constraint where conname = c and conrelid = 'clinic_finance.peer_handovers'::regclass)));
  execute format('alter table clinic_finance.peer_handovers drop constraint %I', c);
end $$;
alter table clinic_finance.peer_handovers add constraint peer_handovers_amount_check check (amount > 0 or (amount = 0 and end_of_shift));

-- 2. the base peer handover body
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$if total <= 0 then raise exception 'مفيش كاش تسلّمه؛ اقفل الوردية عادي'; end if;$a$,
          $b$if total <= 0 and clinic_finance.intermediate_register_of(t.id) is null then raise exception 'مفيش كاش تسلّمه؛ اقفل الوردية عادي'; end if;
      if total = 0 and length(msg) < 5 then raise exception 'الدرج فاضي؟ اكتب السبب في الملاحظة (5 حروف على الأقل)'; end if;$b$],
    array[$a$insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', h.id, 'تسليم تحصيل لزميل', s.id, me) returning id into e;$a$,
          $b$if h.amount > 0 then   -- 20261213920000: a zero handover (intermediate register, end of shift) moves no money
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', h.id, 'تسليم تحصيل لزميل', s.id, me) returning id into e;$b$],
    array[$a$insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', h.amount, 0), (e, '1119', 0, h.amount);$a$,
          $b$insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', h.amount, 0), (e, '1119', 0, h.amount);
      end if;$b$],
    array[$a$'register', r.name, 'opened_at', x.opened_at)$a$,
          $b$'register', r.name, 'opened_at', x.opened_at, 'intermediate', clinic_finance.intermediate_register_of(x.id) is not null)$b$]];
begin
  d := pg_get_functiondef('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)'::regprocedure);
  insert into clinic_finance.zero_handover_saved_defs values ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'peer_handover_pre_main anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;
revoke all on function clinic_finance.peer_handover_pre_main(text, jsonb, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
