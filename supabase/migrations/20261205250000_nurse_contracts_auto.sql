-- New nurses get the standard nursing contracts automatically (owner 2026-12-04): «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»
-- after «كل الممرضين يتعمل لهم عقود خدمات منزلية ويتعمل لهم عقود خدمات تمريض».
-- * clinic_finance.nurse_contract_template: the standard set, one row per service scope (rate / basis / base / deduction / refund
--   policy / fee kind / end date / reference). Seeded from the LIVE «تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20»
--   contracts (20 scopes incl. NUR-F61284) — no scope or rate is hard-coded here. The super admin edits it through
--   public.clinic_finance_nurse_template('set' | 'off'); finance reads it with 'list'. Nothing is deleted ('off' keeps the row).
-- * clinic_finance.ensure_nurse_contracts(person, maker): when the person is a nurse — the linked login has role 'nursing' or
--   'head_nursing' (primary or extra; HR chat: the login role is the source of truth, not people.department / job_id) — is active / on_leave, not 'unclassified',
--   it FILES a PENDING request for every active template scope the person has no active / pending contract on (valid today or later).
--   Same row shape as clinic_finance_doctor_command('contract') (payload + token); from = today (Cairo), to = the template's end.
--   Nothing becomes active here: a DIFFERENT finance account approves in «الحسابات ← الأطباء» (contract_review / «اعتماد الكل»).
--   Maker = my_admin_id() → the person's people.created_by (the HR admin on a hire) → the first active primary super admin.
--   head_nursing counts too (owner 2026-12-04 to the HR chat: «ايوة يتعملها عقد زي بقية الممرضين»). Becoming a non-nurse files / ends nothing.
-- * Plus the in-clinic ER nursing services (owner 2026-12-04 «٢٠٪ … للطوارئ»: injections, cannula, IV, nebulizer, measurements, casts and
--   the like — 49 scopes, the list in scripts/sql/nursing-er-contracts-2026-12-04.sql / PR #1124) at the SAME terms as the seeded 0000180
--   row, reference «طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04».
-- * A scope the person had REJECTED or ENDED is never re-filed automatically (HR review: a profile save must not re-open it).
-- * Triggers (AFTER, never block HR): clinic_people.people INSERT, and UPDATE OF admin_id, status, kind only when one of them really
--   CHANGED (hr_command('person') lists them in every SET); public.admins UPDATE OF role,
--   active (to nursing / head_nursing); public.admin_extra_roles INSERT (nursing / head_nursing). Any error becomes a WARNING so a hire / role change always saves.
-- * Audit: clinic_finance.audit 'nurse_contracts_auto' per person with the scopes filed.
-- Rollback: supabase/rollbacks/20261205250000_nurse_contracts_auto.rollback.sql (pending requests already filed stay; they are
-- ordinary requests the reviewer approves or rejects).
begin;
do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regclass('clinic_people.people') is null
     or to_regclass('public.admin_extra_roles') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'جداول العقود / الموظفين / الأدوار مش موجودة';
  end if;
  if to_regclass('clinic_finance.nurse_contract_template') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.nurse_contract_template(
  scope text primary key check (length(btrim(scope)) between 1 and 200),
  rate numeric not null check (rate >= 0 and rate <= 100),
  basis text not null, base_scope text not null, deduction text not null, refund_policy text not null,
  fee_kind text not null default 'percent' check (fee_kind = 'percent'),
  valid_to date not null,
  reference text not null check (length(btrim(reference)) >= 3),
  active boolean not null default true,
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
alter table clinic_finance.nurse_contract_template enable row level security;
revoke all on clinic_finance.nurse_contract_template from public, anon, authenticated;

insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference)
select distinct on (c.service_scope) c.service_scope, c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind, c.valid_to, c.reference
  from clinic_finance.doctor_contracts c
 where c.status = 'active' and c.fee_kind = 'percent' and c.reference = 'تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20'
 order by c.service_scope, (c.doctor_key = 'EMP-000001') desc, c.created_at;

insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference)
select v.scope, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.fee_kind, t.valid_to, 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04'
  from (values ('0000167'), ('0000168'), ('0000169'), ('0000170'), ('0000171'), ('0000172'), ('0000173'), ('0000174'), ('0000175'), ('0000177'), ('0000186'), ('0000199'), ('0000200'), ('0000207'), ('0000208'), ('0000210'), ('0000211'), ('0000212'), ('0000213'), ('0000216'), ('0000217'), ('0000218'), ('0000219'), ('0000220'), ('0000221'), ('0000222'), ('0000223'), ('0000224'), ('0000225'), ('0000226'), ('0000227'), ('0000228'), ('0000231'), ('0000232'), ('0000234'), ('0000235'), ('0000236'), ('0000237'), ('0000239'), ('0000240'), ('0000243'), ('0000244'), ('0000245'), ('0000246'), ('0000247'), ('0000248'), ('0000249'), ('0000250'), ('0000251')) v(scope)
  join clinic_finance.nurse_contract_template t on t.scope = '0000180'
on conflict (scope) do nothing;

create function clinic_finance.is_nurse_person(p_person uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_people.people p join public.admins a on a.id = p.admin_id
                  where p.id = p_person and a.active and p.status in ('active', 'on_leave') and p.kind <> 'unclassified'
                    and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('nursing', 'head_nursing'))))
$$;

create function clinic_finance.ensure_nurse_contracts(p_person uuid, p_maker uuid default null) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p clinic_people.people%rowtype; t record; maker uuid; today date := (now() at time zone 'Africa/Cairo')::date; n integer := 0;
  filed text[] := '{}'; pl jsonb;
begin
  if not clinic_finance.is_nurse_person(p_person) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('nurse_contracts_auto:' || p_person::text));   -- two saves at once file a scope once
  select * into p from clinic_people.people where id = p_person;
  maker := coalesce(p_maker, public.my_admin_id(), p.created_by,
    (select a.id from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1));
  if maker is null then return 0; end if;
  for t in select * from clinic_finance.nurse_contract_template where active and valid_to >= today order by scope loop
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope
                           and (c.status in ('active', 'pending') and c.valid_to >= today or c.status = 'rejected' or c.ended_at is not null));
    pl := jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', t.scope, 'from', today, 'to', t.valid_to,
      'fee_kind', t.fee_kind, 'rate', t.rate, 'basis', t.basis, 'base_scope', t.base_scope, 'deduction', t.deduction,
      'refund_policy', t.refund_policy, 'reference', t.reference,
      'note', 'تلقائي لممرض/ة جديد — قرار المالك 2026-12-04 «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»');
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, status, fee_kind)
    values (p.code, p.full_name, t.scope, today, t.valid_to, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.reference,
      pl, maker, gen_random_uuid(), 'pending', t.fee_kind);
    n := n + 1; filed := filed || t.scope;
  end loop;
  if n > 0 then
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (maker, 'nurse_contracts_auto', p.id, jsonb_build_object('person', p.code, 'scopes', to_jsonb(filed), 'count', n));
  end if;
  return n;
end $$;
revoke all on function clinic_finance.is_nurse_person(uuid), clinic_finance.ensure_nurse_contracts(uuid, uuid) from public, anon, authenticated;

create function clinic_finance.nurse_contracts_people_trg() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  begin perform clinic_finance.ensure_nurse_contracts(new.id);
  exception when others then raise warning 'nurse_contracts_auto (person %): %', new.code, sqlerrm; end;
  return null;
end $$;
create function clinic_finance.nurse_contracts_admin_trg() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
declare pid uuid;
begin
  if tg_table_name = 'admins' then select id into pid from clinic_people.people where admin_id = new.id;
  else select id into pid from clinic_people.people where admin_id = new.admin_id; end if;
  if pid is not null then
    begin perform clinic_finance.ensure_nurse_contracts(pid);
    exception when others then raise warning 'nurse_contracts_auto (admin %): %', pid, sqlerrm; end;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.nurse_contracts_people_trg(), clinic_finance.nurse_contracts_admin_trg() from public, anon, authenticated;
create trigger zz_nurse_contracts_auto after insert on clinic_people.people
  for each row execute function clinic_finance.nurse_contracts_people_trg();
create trigger zz_nurse_contracts_auto_upd after update of admin_id, status, kind on clinic_people.people
  for each row when (old.admin_id is distinct from new.admin_id or old.status is distinct from new.status or old.kind is distinct from new.kind)
  execute function clinic_finance.nurse_contracts_people_trg();
create trigger zz_nurse_contracts_auto after update of role, active on public.admins
  for each row when (new.role in ('nursing', 'head_nursing') and (old.role is distinct from new.role or old.active is distinct from new.active))
  execute function clinic_finance.nurse_contracts_admin_trg();
create trigger zz_nurse_contracts_auto after insert on public.admin_extra_roles
  for each row when (new.role in ('nursing', 'head_nursing')) execute function clinic_finance.nurse_contracts_admin_trg();

-- API: list (finance view), set / off (super admin), run_all (super admin: file what is missing for every current nurse)
create function public.clinic_finance_nurse_template(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; s text; n integer := 0; r record;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action = 'list' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('rows', coalesce((select jsonb_agg(to_jsonb(t) - 'updated_by' order by t.scope) from clinic_finance.nurse_contract_template t), '[]'::jsonb));
  end if;
  if not public.has_role('super_admin') then raise exception 'قايمة عقود التمريض بيعدّلها السوبر أدمن بس' using errcode = '42501'; end if;
  me := public.my_admin_id();
  s := nullif(btrim(p_payload->>'scope'), '');
  if p_action = 'set' then
    if s is null then raise exception 'اختار الخدمة'; end if;
    insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, valid_to, reference, active, updated_by, updated_at)
    values (s, (p_payload->>'rate')::numeric, coalesce(p_payload->>'basis', 'performed'), coalesce(p_payload->>'base_scope', 'service'),
            coalesce(p_payload->>'deduction', 'none'), coalesce(p_payload->>'refund_policy', 'proportional_revenue'),
            (p_payload->>'valid_to')::date, btrim(p_payload->>'reference'), true, me, now())
    on conflict (scope) do update set rate = excluded.rate, basis = excluded.basis, base_scope = excluded.base_scope, deduction = excluded.deduction,
      refund_policy = excluded.refund_policy, valid_to = excluded.valid_to, reference = excluded.reference, active = true, updated_by = me, updated_at = now();
    insert into clinic_finance.audit(actor, action, detail) values (me, 'nurse_template_set', p_payload);
    return jsonb_build_object('ok', true);
  elsif p_action = 'off' then
    update clinic_finance.nurse_contract_template set active = false, updated_by = me, updated_at = now() where scope = s;
    if not found then raise exception 'الخدمة مش في القايمة'; end if;
    insert into clinic_finance.audit(actor, action, detail) values (me, 'nurse_template_off', jsonb_build_object('scope', s));
    return jsonb_build_object('ok', true);
  elsif p_action = 'run_all' then
    for r in select p.id from clinic_people.people p where clinic_finance.is_nurse_person(p.id) loop
      n := n + clinic_finance.ensure_nurse_contracts(r.id, me);
    end loop;
    return jsonb_build_object('filed', n);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_nurse_template(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_nurse_template(text, jsonb) to authenticated;
commit;
