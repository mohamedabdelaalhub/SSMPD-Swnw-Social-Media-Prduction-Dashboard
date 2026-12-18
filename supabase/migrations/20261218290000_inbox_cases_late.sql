-- 20261218290000 — P5 of the cashier-flow build plan (server; Main 10 assigned it to Finance 6, 2026-12-18): «للمراجعة النهاردة» gains
--   (a) source 'cash_case' — a cash case nobody has settled yet (settle_status null or 'rejected') whose settle amount is > 0
--       (clinic_finance.case_settle_amount, 20261125050000 — 0 = already inside another case: nothing to decide).
--       Row: id, amount (= the settle amount), difference (signed), register, cashier_id / by (the shift's cashier), at, status, mine
--       (= the caller is that cashier: the case RPCs refuse him), kinds[] (the settle kinds the server accepts), last_note.
--       Decided through ONE new RPC public.clinic_finance_case_decide(id, choice, note, person, token):
--         'center'       → the remaining EXISTING steps (clinic_finance_case_step review / responsibility 'no_employee_fault' /
--                          decision 'no_employee_charge') + the EXISTING settle REQUEST (kind shortage_expense, or surplus_income for a
--                          surplus). The settlement stays TWO-person (owner 2026-12-18): it now waits as 'cash_case_settle' (20261218280000).
--         'employee'     → steps with responsibility 'employee' (person, default = the shift's cashier) / decision 'refer_management'
--                          + settle request 'shortage_employee' (a debt that payroll deducts, P1 20261218175000). Shortage only.
--         'needs_review' → nothing moves: the note is stored (audit 'cash_case_needs_review') and shown as last_note.
--       Steps already done are skipped; a step whose stored answer conflicts with the choice is refused by the existing RPC.
--   (b) handovers waiting > 12 h: every row of the existing 'handovers' group (transfers to the main) carries late (boolean) and
--       hours; and pending colleague handovers older than 12 h are listed as source 'late_handover' (read-only, readonly = true: only the
--       receiver can receive and the giver can cancel). Blind receipt: no amount on a row whose receiver is the caller.
--   counts: requests += the cash_case rows not mine; late_handover rows are not counted (nothing to press). counts.late_handovers added.
-- Wrapper by rename: public.clinic_review_inbox → clinic_finance.review_inbox_before_cases (still called first). No data touched by the
-- inbox; case_decide writes only through the existing case RPCs + one audit row.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_cases()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('public.clinic_finance_case_step(uuid,text,text,text,uuid,text)') is null
     or to_regprocedure('public.clinic_finance_case_settle(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null
     or to_regclass('clinic_finance.peer_handovers') is null then
    raise exception 'طبّق «للمراجعة النهاردة» وفروق الخزينة وتسويتها وتسليم الزميل الأول'; end if;
end $$;

-- (a) the «قرّر» sheet: one call for the FM
create function public.clinic_finance_case_decide(p_id uuid, p_choice text, p_note text, p_person uuid default null, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('review'); c clinic_finance.cash_cases%rowtype; s clinic_finance.shifts%rowtype;
  note text := btrim(coalesce(p_note, '')); k text; who uuid;
begin
  if p_choice is null or p_choice not in ('center', 'employee', 'needs_review') then raise exception 'اختار القرار' using hint = 'case_choice'; end if;
  if length(note) < 3 then raise exception 'اكتب السبب (3 حروف على الأقل)'; end if;
  select * into c from clinic_finance.cash_cases where id = p_id;
  if not found then raise exception 'ملف الفرق غير موجود'; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  if s.cashier_id = me then raise exception 'لا يمكن التحقيق في فرق ورديتك بنفسك' using errcode = '42501'; end if;
  if c.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل' using hint = 'case_settled'; end if;
  if p_choice = 'needs_review' then
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_needs_review', c.id, jsonb_build_object('note', left(note, 1000)));
    return jsonb_build_object('id', c.id, 'choice', p_choice, 'status', c.status);
  end if;
  if p_choice = 'employee' and c.difference > 0 then raise exception 'الزيادة مبتتحمّلش على موظف — اختار «إيراد»' using hint = 'case_choice'; end if;
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  who := case when p_choice = 'employee' then coalesce(p_person, s.cashier_id) end;
  k := case when c.difference > 0 then 'surplus_income' when p_choice = 'employee' then 'shortage_employee' else 'shortage_expense' end;
  if c.status = 'recorded' then perform public.clinic_finance_case_step(c.id, 'review', note); c.status := 'reviewed'; end if;
  if c.status = 'reviewed' then
    perform public.clinic_finance_case_step(c.id, 'responsibility', note, case when p_choice = 'employee' then 'employee' else 'no_employee_fault' end, who);
    c.status := 'responsibility';
  end if;
  if c.status = 'responsibility' then
    perform public.clinic_finance_case_step(c.id, 'decision', note, null, null, case when p_choice = 'employee' then 'refer_management' else 'no_employee_charge' end);
  end if;
  perform public.clinic_finance_case_settle('request', jsonb_build_object('id', c.id, 'kind', k, 'note', note), p_token);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_decide', c.id, jsonb_build_object('choice', p_choice, 'kind', k, 'person', who));
  return jsonb_build_object('id', c.id, 'choice', p_choice, 'kind', k, 'settle_status', 'pending');
end $$;
revoke all on function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid) from public, anon;
grant execute on function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid) to authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_cases;
revoke all on function clinic_finance.review_inbox_before_cases() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_cases_late wrapper
declare r jsonb := clinic_finance.review_inbox_before_cases(); me uuid := public.my_admin_id(); rev boolean;
  cases jsonb := '[]'::jsonb; late jsonb := '[]'::jsonb; hs jsonb; n int; nl int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  rev := coalesce(clinic_finance.allowed('review'), false);
  -- (b) transfers to the main: late flag on the existing rows
  if jsonb_typeof(r->'handovers') = 'array' and jsonb_array_length(r->'handovers') > 0 then
    select coalesce(jsonb_agg(h || jsonb_build_object('hours', floor(extract(epoch from now() - (h->>'at')::timestamptz) / 3600),
             'late', (h->>'at')::timestamptz < now() - interval '12 hours') order by ord), '[]'::jsonb)
      into hs from jsonb_array_elements(r->'handovers') with ordinality x(h, ord);
    r := jsonb_set(r, '{handovers}', hs);
  end if;
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_case', 'kind', case when c.difference > 0 then 'surplus' else 'shortage' end,
               'id', c.id, 'amount', clinic_finance.case_settle_amount(c.id), 'difference', c.difference, 'status', c.status,
               'register', rg.name, 'cashier_id', sh.cashier_id, 'by', (select a.name from public.admins a where a.id = sh.cashier_id),
               'at', coalesce(sh.closed_at, c.updated_at), 'mine', sh.cashier_id = me, 'settle_status', c.settle_status,
               'kinds', case when c.difference > 0 then '["surplus_income"]'::jsonb else '["shortage_expense","shortage_employee"]'::jsonb end,
               'last_note', (select au.detail->>'note' from clinic_finance.audit au where au.entity_id = c.id and au.action = 'cash_case_needs_review'
                              order by au.created_at desc limit 1),
               'rpc', 'clinic_finance_case_decide', 'action', 'decide') order by coalesce(sh.closed_at, c.updated_at)), '[]'::jsonb)
        into cases
        from clinic_finance.cash_cases c join clinic_finance.shifts sh on sh.id = c.shift_id
        left join clinic_finance.registers rg on rg.id = sh.register_id
       where (c.settle_status is null or c.settle_status = 'rejected') and clinic_finance.case_settle_amount(c.id) > 0;
    exception when others then cases := '[]'::jsonb; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'late_handover', 'kind', case when h.end_of_shift then 'end_of_shift' else 'peer' end,
               'id', h.id, 'amount', case when ts.cashier_id = me then null else h.amount end,
               'from', (select a.name from public.admins a where a.id = fs.cashier_id), 'to', (select a.name from public.admins a where a.id = ts.cashier_id),
               'register', rg.name, 'at', h.created_at, 'hours', floor(extract(epoch from now() - h.created_at) / 3600), 'late', true,
               'to_shift_open', ts.status = 'open' and ts.ended_at is null, 'readonly', true, 'mine', true) order by h.created_at), '[]'::jsonb)
        into late
        from clinic_finance.peer_handovers h join clinic_finance.shifts fs on fs.id = h.from_shift join clinic_finance.shifts ts on ts.id = h.to_shift
        left join clinic_finance.registers rg on rg.id = ts.register_id
       where h.status = 'pending' and h.created_at < now() - interval '12 hours';
    exception when others then late := '[]'::jsonb; end;
  end if;
  select count(*) into n from jsonb_array_elements(cases) e where not coalesce((e->>'mine')::boolean, false);
  nl := jsonb_array_length(late)
      + coalesce((select count(*) from jsonb_array_elements(coalesce(r->'handovers', '[]'::jsonb)) e where coalesce((e->>'late')::boolean, false)), 0);
  if jsonb_array_length(cases) + jsonb_array_length(late) > 0 then
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || cases || late);
  end if;
  if n > 0 then
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  end if;
  r := jsonb_set(r, '{counts,late_handovers}', to_jsonb(nl));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
commit;
