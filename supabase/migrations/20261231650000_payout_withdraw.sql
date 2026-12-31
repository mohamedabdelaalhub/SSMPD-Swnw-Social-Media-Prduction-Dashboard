-- Who asked for a doctor payout may take the request back while nobody has decided it.
-- Before: a request filed by the financial manager could not be approved or rejected by anyone (only the financial manager reviews, and never their own request), so its invoices stayed held and the
-- month could not be closed. Who should review such a request is the owner's decision and is NOT changed here: the review rule is untouched. This only lets the requester withdraw it: the request
-- closes as rejected with «صاحب الطلب سحبه» and the reason, no money moves, and its invoices are free to be asked for again. A request from the reception keeps its own window.
-- Rollback: supabase/rollbacks/20261231650000_payout_withdraw.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
create function clinic_finance.payout_withdraw(p jsonb) returns uuid language plpgsql security definer set search_path to 'pg_catalog', 'public' as $$
declare me uuid; r clinic_finance.doctor_payouts%rowtype; why text := btrim(coalesce(p->>'note', ''));
begin
  perform clinic_finance.lock_day();
  me := clinic_finance.require_access('create');
  select * into r from clinic_finance.doctor_payouts where id = clinic_finance.try_uuid(p->>'id') for update;
  if not found or r.created_by <> me then raise exception 'السحب لصاحب الطلب بس' using errcode = '42501'; end if;
  if exists (select 1 from clinic_finance.desk_payouts d where d.payout_id = r.id) then raise exception 'الطلب ده من الاستقبال — راجعه من شاشة صرف الدكتور'; end if;
  if r.status <> 'pending' then raise exception 'الطلب اتاخد فيه قرار خلاص'; end if;
  if length(why) < 3 then raise exception 'اكتب سبب السحب'; end if;
  update clinic_finance.doctor_payouts set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = 'صاحب الطلب سحبه — ' || left(why, 300) where id = r.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_payout_withdraw', r.id, jsonb_build_object('note', why, 'gross', r.gross, 'doctor_key', r.doctor_key));
  return r.id;
end $$;
revoke all on function clinic_finance.payout_withdraw(jsonb) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_doctor_command(text,jsonb,uuid)', $q$declare k text; amt numeric;
begin
$q$,
     $q$declare k text; amt numeric;
begin
  if p_action = 'payout_withdraw' then return clinic_finance.payout_withdraw(p_payload); end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
