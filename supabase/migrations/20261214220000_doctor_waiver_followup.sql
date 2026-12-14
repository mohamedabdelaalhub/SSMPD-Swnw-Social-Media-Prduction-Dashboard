-- «تنازل الطبيب» — follow-up of 20261214170000 (applied live 2026-12-14). Owner answers (via main chat, 2026-12-14):
--   (1) «ده بيبقى لصالح المريض مش لصالح المركز»: the PERMANENT waiver in a doctor's contract (doctor + service) now goes to the PATIENT,
--       exactly like the per-line waiver: every line of that doctor + service gets the doctor's share off as the «تنازل الطبيب» discount
--       part, and the doctor fee on it is 0.
--   (2) waived lines must show in the EXISTING doctor dues / settlement screens (the reception desk «حساب الطبيب» used at settlement,
--       and the accounting doctor dues) with fee 0 and a clear «اتنازل عن أتعابه» flag + who / when — without changing any amount.
-- How:
--   * clinic_reception.fee_rate_base(order, contract, rate) = the fee_rate text saved by 20261214170000 BEFORE its waiver patch (exact
--     text, function renamed by one anchored replace) — the doctor's normal rate even under a waiver, for the share only.
--   * clinic_reception.line_relief_term_share(order): the agreement the order would execute with (provider + service code, active today,
--     linked to a contract) + an ACTIVE term of that contract on that code valid today → the share = the line_relief_share formula
--     ((net − platform cut − referral cut) × fee_rate_base ÷ 100, net after an approved exceptional discount).
--   * clinic_reception.line_relief_term_apply(order): when the line is clean (clinic_reception.line_relief_block = null — not executed,
--     no package / offer / insurance or entity payer / other discount) and has no waiver yet, writes an APPROVED waiver row
--     (confirm_mode 'term', created_by = the line's creator, decided_at = now, no decider — the contract approval is the decision) and the line discount
--     (clinic_reception.line_relief_apply). Never blocks creating an order: any failure is skipped (the fee is still 0 by the term).
--   * it runs (a) AFTER INSERT on clinic_reception.orders (trigger line_relief_term_on_order — at order / pricing time, never at posting,
--     so it does not depend on when the fee is posted), and (b) when a term is approved, on that code's still-«ordered» lines of open visits.
--   * line_reliefs.confirm_mode accepts 'term' (CHECK replaced; old definition saved).
--   * public.clinic_reception_line_relief (anchored, each anchor once, old text saved): term approval applies (b); the statement flag says
--     «تنازل دائم في العقد» for a term row.
--   * public.clinic_reception_doctor_payout 'detail' (the desk) and clinic_finance.doctor_dues (accounting) ADD waived_cases[]:
--     clinic_reception.line_relief_waived_cases(doctor_key, from, to) — each waived line (and term-waived execution) of the doctor: case,
--     date, service, price, what the patient got off, doctor_fee (0), flag «اتنازل عن أتعابه», how (the doctor confirmed / recorded by the
--     super admin with a reference / permanent in the contract), by whom, when. Rename-wraps: every other key, check and amount unchanged.
-- Nothing removed. Rollback: supabase/rollbacks/20261214220000_doctor_waiver_followup.rollback.sql (refused while a 'term' row exists)
-- Live dry-run (rolled back): tests/doctor-waiver-followup-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.waiver_followup_saved_defs') is not null or to_regprocedure('clinic_reception.fee_rate_base(uuid,uuid,numeric)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)') is null or to_regclass('clinic_reception.line_relief_saved_defs') is null
     or not exists (select 1 from clinic_reception.line_relief_saved_defs where name = 'fee_rate') then
    raise exception 'طبّق 20261214170000 (الخصم الاستثنائي وتنازل الطبيب) الأول'; end if;
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.doctor_dues(text,date,date)') is null then
    raise exception 'حساب الطبيب (clinic_reception_doctor_payout / doctor_dues) غير موجود'; end if;
end $$;

create table clinic_reception.waiver_followup_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.waiver_followup_saved_defs enable row level security;
revoke all on clinic_reception.waiver_followup_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the doctor's normal rate (no waiver)
do $$
declare d text := (select def from clinic_reception.line_relief_saved_defs where name = 'fee_rate'); a text := 'FUNCTION clinic_reception.fee_rate('; n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'fee_rate (saved): الاسم موجود % مرة (لازم مرة واحدة)', n; end if;
  execute replace(d, a, 'FUNCTION clinic_reception.fee_rate_base(');
end $$;
revoke all on function clinic_reception.fee_rate_base(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ confirm_mode 'term'
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_reception.line_reliefs'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) like '%confirm_mode%' and pg_get_constraintdef(oid) like '%recorded%' and pg_get_constraintdef(oid) not like '%status%';
  if c is null then raise exception 'line_reliefs confirm_mode check not found'; end if;
  insert into clinic_reception.waiver_followup_saved_defs values ('constraint:' || c,
    pg_get_constraintdef((select oid from pg_constraint where conname = c and conrelid = 'clinic_reception.line_reliefs'::regclass)));
  execute format('alter table clinic_reception.line_reliefs drop constraint %I', c);
end $$;
alter table clinic_reception.line_reliefs add constraint line_reliefs_confirm_mode_check check (confirm_mode in ('doctor', 'recorded', 'term'));

-- ------------------------------------------------------------------------------------------------ the term share of a line
create function clinic_reception.line_relief_term_share(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; tm clinic_finance.doctor_fee_waiver_terms%rowtype;
  v_today date := (now() at time zone 'Africa/Cairo')::date; v_gross numeric; v_net numeric; v_rate numeric; v_share numeric; v_centre numeric;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return null; end if;
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null; end if;
  select * into tm from clinic_finance.doctor_fee_waiver_terms t
   where t.contract_id = ag.finance_contract_id and t.service_code = o.snapshot->>'code' and t.status = 'active'
     and t.valid_from <= v_today and (t.ended_on is null or v_today < t.ended_on)
   order by t.valid_from desc limit 1;
  if not found then return null; end if;
  v_gross := round(o.price * o.quantity, 2);
  if v_gross <= 0 then return null; end if;
  v_centre := coalesce((select rr.percent from clinic_reception.line_reliefs rr where rr.order_id = o.id and rr.kind = 'discount' and rr.status = 'approved'), 0);
  v_net := round(v_gross * (1 - v_centre / 100), 2);
  v_rate := coalesce(clinic_reception.fee_rate_base(o.id, ag.finance_contract_id, ag.rate), 0);
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id)) * v_rate / 100, 2));
  return jsonb_build_object('term_id', tm.id, 'gross', v_gross, 'rate', v_rate, 'share', v_share,
    'percent', round(v_share * 100 / v_gross, 2));
end $$;
revoke all on function clinic_reception.line_relief_term_share(uuid) from public, anon, authenticated;

-- apply it to one clean line (returns the percent, or null); never raises
create function clinic_reception.line_relief_term_apply(p_order uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; sh jsonb; pct numeric; r clinic_reception.line_reliefs%rowtype;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'ordered' or o.entitlement_id is not null then return null; end if;
  if exists (select 1 from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'waiver' and x.status in ('pending', 'approved')) then return null; end if;
  if clinic_reception.line_relief_block(o.id) is not null then return null; end if;
  sh := clinic_reception.line_relief_term_share(o.id);
  pct := (sh->>'percent')::numeric;
  if sh is null or coalesce(pct, 0) <= 0 then return null; end if;
  begin
    insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, status, confirm_mode, created_by, token, decided_at)
      values (o.workspace_id, o.id, 'waiver', pct, round(o.price * o.quantity * pct / 100, 2), round(o.price * o.quantity, 2), o.provider_id,
              'تنازل دائم في عقد الدكتور على الخدمة دي', 'approved', 'term', o.created_by, gen_random_uuid(), now())
      returning * into r;
    perform clinic_reception.line_relief_apply(o.id);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (o.workspace_id, o.created_by, 'line_relief_waiver_term', r.id, (to_jsonb(r) - 'token') || jsonb_build_object('term_id', sh->>'term_id'));
  exception when others then return null;
  end;
  return pct;
end $$;
revoke all on function clinic_reception.line_relief_term_apply(uuid) from public, anon, authenticated;

create function clinic_reception.line_relief_term_on_order() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'ordered' and new.entitlement_id is null
     and exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.status = 'active' and t.service_code = new.snapshot->>'code') then
    perform clinic_reception.line_relief_term_apply(new.id);
  end if;
  return null;
end $$;
revoke all on function clinic_reception.line_relief_term_on_order() from public, anon, authenticated;
create trigger line_relief_term_on_order after insert on clinic_reception.orders
  for each row execute function clinic_reception.line_relief_term_on_order();

-- ------------------------------------------------------------------------------------------------ the RPC (in place)
do $$
declare d text := pg_get_functiondef('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'::regprocedure); p record; n int;
begin
  insert into clinic_reception.waiver_followup_saved_defs(name, def) values ('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', d);
  for p in select * from (values
      ($a$decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '') where id = t.id returning * into t;$a$,
       $b$decision_note = nullif(left(btrim(coalesce(p->>'note', '')), 300), '') where id = t.id returning * into t;
        -- 20261214220000: the waiver goes to the patient — the still-«ordered» lines of open visits get it now
        perform clinic_reception.line_relief_term_apply(x.id) from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
         where x.status = 'ordered' and v.status = 'open' and x.snapshot->>'code' = t.service_code;$b$),
      ($a$'flag', 'تنازل عن أتعاب الخدمة دي',$a$,
       $b$'flag', case when rr.confirm_mode = 'term' then 'تنازل دائم في العقد' else 'تنازل عن أتعاب الخدمة دي' end,$b$)) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'clinic_reception_line_relief: السطر المتوقع موجود % مرة (لازم مرة واحدة): % (md5 %)', n, left(p.a, 60), md5(d); end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ waived cases of a doctor
create function clinic_reception.line_relief_waived_cases(p_doctor text, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(z.j order by z.at desc), '[]'::jsonb) from (
    select coalesce(oo.completed_at, rr.decided_at, rr.created_at) at, jsonb_build_object('order_id', oo.id, 'source', 'line',
      'invoice_id', (select i.id from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'reference', (select 'RX-' || (to_jsonb(i)->>'invoice_no') from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'created_at', coalesce(oo.completed_at, rr.decided_at, rr.created_at), 'executed', oo.status = 'completed',
      'case', pt.name || ' — ' || coalesce(pt.file_no, ''), 'service', coalesce(oo.snapshot->>'name', s.name), 'gross', rr.gross, 'waived', rr.amount,
      'doctor_fee', coalesce(oo.doctor_fee, 0), 'flag', 'اتنازل عن أتعابه',
      'how', case rr.confirm_mode when 'doctor' then 'الدكتور أكد التنازل من حسابه' when 'recorded' then 'السوبر أدمن سجّل تأكيد الدكتور: ' || coalesce(rr.confirm_ref, '')
                 else 'تنازل دائم في عقد الدكتور' end,
      'by', case when rr.confirm_mode = 'term'
                 then (select a.name from clinic_finance.doctor_fee_waiver_terms t join public.admins a on a.id = t.decided_by
                        join clinic_reception.doctor_agreements ag on ag.finance_contract_id = t.contract_id and ag.provider_id = oo.provider_id
                         and ag.service_code = oo.snapshot->>'code'
                       where t.service_code = oo.snapshot->>'code' and t.status in ('active', 'ended') order by t.decided_at desc limit 1)
                 else (select a.name from public.admins a where a.id = rr.decided_by) end,
      'at', coalesce(rr.decided_at, rr.created_at), 'reason', rr.reason) j
      from clinic_reception.line_reliefs rr join clinic_reception.orders oo on oo.id = rr.order_id
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.patients pt on pt.id = v.patient_id
      left join clinic_reception.services s on s.id = oo.service_id join clinic_reception.providers pr on pr.id = rr.provider_id
     where rr.kind = 'waiver' and rr.status = 'approved' and oo.status <> 'cancelled' and pr.doctor_key = p_doctor
       and (coalesce(oo.completed_at, rr.decided_at, rr.created_at) at time zone 'Africa/Cairo')::date between p_from and p_to
    union all
    select oo.completed_at, jsonb_build_object('order_id', oo.id, 'source', 'term',
      'invoice_id', (select i.id from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'reference', (select 'RX-' || (to_jsonb(i)->>'invoice_no') from clinic_reception.invoices i where i.order_id = oo.id order by i.created_at limit 1),
      'created_at', oo.completed_at, 'executed', true, 'case', pt.name || ' — ' || coalesce(pt.file_no, ''), 'service', coalesce(oo.snapshot->>'name', s.name),
      'gross', round(oo.price * oo.quantity, 2), 'waived', 0, 'doctor_fee', coalesce(oo.doctor_fee, 0), 'flag', 'اتنازل عن أتعابه',
      'how', 'تنازل دائم في عقد الدكتور', 'by', (select a.name from public.admins a where a.id = tt.decided_by), 'at', tt.decided_at, 'reason', tt.reason)
      from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
      join clinic_finance.doctor_fee_waiver_terms tt on tt.contract_id = ag.finance_contract_id and tt.service_code = oo.snapshot->>'code' and tt.status in ('active', 'ended')
       and tt.valid_from <= (oo.completed_at at time zone 'Africa/Cairo')::date and (tt.ended_on is null or (oo.completed_at at time zone 'Africa/Cairo')::date < tt.ended_on)
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.patients pt on pt.id = v.patient_id
      left join clinic_reception.services s on s.id = oo.service_id join clinic_reception.providers pr on pr.id = oo.provider_id
     where oo.status = 'completed' and pr.doctor_key = p_doctor and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and not exists (select 1 from clinic_reception.line_reliefs rr where rr.order_id = oo.id and rr.kind = 'waiver' and rr.status = 'approved')) z $$;
revoke all on function clinic_reception.line_relief_waived_cases(text, date, date) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the desk «حساب الطبيب» ('detail')
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_waivers;
alter function public.doctor_payout_before_waivers(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_waivers(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; k text; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  out := clinic_finance.doctor_payout_before_waivers(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    out := out || jsonb_build_object('waived_cases', case when nullif(btrim(coalesce(k, '')), '') is null then '[]'::jsonb
                                                          else clinic_reception.line_relief_waived_cases(k, v_today - 60, v_today) end);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ the accounting dues
alter function clinic_finance.doctor_dues(text, date, date) rename to doctor_dues_before_waivers;
revoke all on function clinic_finance.doctor_dues_before_waivers(text, date, date) from public, anon, authenticated;
create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d jsonb; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  d := clinic_finance.doctor_dues_before_waivers(p_doctor, p_from, p_to);   -- access check + every line and amount as before
  if jsonb_typeof(d) <> 'object' then return d; end if;
  return d || jsonb_build_object('waived_cases', clinic_reception.line_relief_waived_cases(p_doctor,
    coalesce(p_from, date_trunc('month', v_today)::date), coalesce(p_to, v_today)));
end $$;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
