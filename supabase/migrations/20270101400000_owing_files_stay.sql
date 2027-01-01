-- The file of a patient who left owing does not disappear after 30 days (check I-F14), and «ملفات مفتوحة الآن» counts only those who are inside (check I-F34).
-- Before: the list of the accounts kept a file for 30 days after the exit, whatever was left on it; after that nobody saw the amount again.
-- Now a file stays in the list as long as something is open on it: an amount left on the patient, a line without a price or without its payer's share, a correction that waits, or a payment asked and not received.
--   A file with nothing open leaves the list after 30 days, as before. The screen counts them apart («خرجوا والحساب مفتوح»).
-- The old files are found with one sum over their lines (the same split as case_file.parts), not one file after another.
-- Rollback: supabase/rollbacks/20270101400000_owing_files_stay.rollback.sql · PGlite: tests/owing-files-stay-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.open_after(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
-- the accounts of a branch whose patient left more than 30 days ago and on which something is still open
create function case_file.open_after(p_branch uuid) returns setof uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from case_file.accounts a join inpatient.stays y on y.id = a.stay_id
    left join lateral (select coalesce(sum(z.received) filter (where z.state = 'paid'), 0) paid, coalesce(bool_or(z.state = 'waiting'), false) ask from case_file.payments z where z.account_id = a.id) z on true
    left join lateral (select coalesce(sum(case when l.state <> 'on' or l.amount is null then 0 when y.payer = 'cash' or l.bearer = 'patient' then l.amount when l.bearer = 'payer' then 0 else l.amount - round(l.amount * a.payer_share / 100, 2) end), 0) due,
        coalesce(bool_or(l.state = 'waiting' or (l.state = 'on' and not l.reversed and l.reverses is null
          and ((l.amount is null and not exists (select 1 from case_file.lines k where k.corrects = l.id and k.state = 'on')) or (l.amount <> 0 and y.payer <> 'cash' and l.bearer not in ('patient', 'payer') and a.payer_share is null)))), false) open
      from case_file.lines l where l.account_id = a.id) l on true
   where a.branch_id = p_branch and y.ended_at <= now() - interval '30 days' and (l.open or z.ask or l.due > z.paid) $$;
revoke all on function case_file.open_after(uuid) from public, anon, authenticated;
-- grant-decision: case_file.open_after

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.board$',
       $a$(y.ended_at is null or y.ended_at > now() - interval '30 days')));$a$,
       $b$(y.ended_at is null or y.ended_at > now() - interval '30 days' or a.id in (select case_file.open_after(p_branch)))));$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
