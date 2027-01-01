-- Approvals and claims of a hospital
-- A dry run of 20270103600000_hospital_claims.sql on the live server, where 20270102120000 (the bill) is already applied. Invented accounts (@invalid.test), an invented patient, payer and prices only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint claims_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_claims%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_claims' and t.tgname <> 'hospital_claims_limit'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('hospital_claims') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('hospital_bill.bills') is null or to_regclass('hospital.op_items') is null then raise exception 'طبّق 20270102120000 وملفات العمليات الأول'; end if;
end $$;

create schema hospital_claims;
revoke all on schema hospital_claims from public, anon, authenticated;
insert into hospital.duties(code, name, services, sort) values ('claim_reviewer', 'المراجعة الطبية للمطالبات', '{hospital_claims}', 9801);

-- ───────────────────────── tables ─────────────────────────
create table hospital_claims.branches (
  branch_id uuid primary key references hospital_bill.branches(branch_id),
  claims_on boolean not null default false                                     -- THE switch
);
create table hospital_claims.payers (
  id integer generated always as identity primary key, branch_id uuid not null references hospital_claims.branches(branch_id), name text not null check (length(btrim(name)) between 2 and 120),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (branch_id, name), unique (id, branch_id)
);
-- the instructions of a payer: a change is a new row; the last approved one is in force
create table hospital_claims.terms (
  id bigint generated always as identity primary key, branch_id uuid not null, payer_id integer not null, price_list text not null default '' check (length(price_list) <= 120),
  share numeric(5,2) check (share between 0 and 100), cap numeric(12,2) check (cap >= 0), class_id integer, fee numeric(5,2) check (fee between 0 and 100),   -- what the contract says; null = «من الخطاب». share = the patient's
  needs text[] not null default '{}' check (needs <@ array['admission', 'operations', 'care', 'endoscopy', 'radiology', 'implants']),
  alert_percent integer not null check (alert_percent between 1 and 100), send_days integer not null check (send_days between 1 and 365), reply_hours integer not null check (reply_hours between 1 and 2160), pay_days integer check (pay_days between 1 and 365),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), ok boolean, decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text check (length(decide_note) <= 500),
  foreign key (payer_id, branch_id) references hospital_claims.payers(id, branch_id), foreign key (class_id, branch_id) references case_file.classes(id, branch_id), check (num_nonnulls(ok, decided_by, decided_at) in (0, 3)), check (decided_by <> by_id)
);
create unique index terms_one_open on hospital_claims.terms(payer_id) where ok is null;
-- what was asked from the payer and what it answered. state waiting → approved · partial · refused, once
create table hospital_claims.approvals (
  id uuid primary key default gen_random_uuid(), n bigint generated always as identity, branch_id uuid not null, account_id uuid not null, payer_id integer, scope text not null check (scope in ('stay', 'extend', 'item')),
  item text not null default '' check (length(item) <= 200), line_id bigint references case_file.lines(id), op_item uuid references hospital.op_items(id), again_of uuid references hospital_claims.approvals(id),
  why text check (why in ('days', 'operation', 'complication', 'amount')), ask_no text not null default '' check (length(ask_no) <= 60), ask_amount numeric(12,2) check (ask_amount > 0), ask_days integer check (ask_days > 0), ask_note text not null default '' check (length(ask_note) <= 500), ask_file uuid,
  by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  state text not null default 'waiting' check (state in ('waiting', 'approved', 'partial', 'refused')), no text check (length(btrim(no)) between 1 and 60), amount numeric(12,2) check (amount > 0), days integer check (days between 1 and 999), share numeric(5,2) check (share between 0 and 100), cap numeric(12,2) check (cap >= 0), class_id integer, until date,
  file_id uuid, reason text check (length(btrim(reason)) between 3 and 500), bearer text check (bearer in ('patient', 'again')), told text check (told in ('patient', 'companion')), told_at timestamptz, replied_by uuid references public.admins(id), replied_at timestamptz,
  cancelled_by uuid references public.admins(id), cancelled_at timestamptz, cancel_reason text check (length(btrim(cancel_reason)) between 3 and 500),
  unique (id, branch_id), foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), foreign key (payer_id, branch_id) references hospital_claims.payers(id, branch_id), foreign key (class_id, branch_id) references case_file.classes(id, branch_id),
  foreign key (ask_file, branch_id) references hospital_bill.files(id, branch_id), foreign key (file_id, branch_id) references hospital_bill.files(id, branch_id),
  check ((state = 'waiting') = (replied_at is null)), check ((replied_at is null) = (replied_by is null)), check (scope <> 'item' or length(btrim(item)) >= 2), check ((scope = 'extend') = (why is not null)), check (scope = 'stay' or (share is null and cap is null and class_id is null)), check (op_item is null or scope = 'item'),
  check (state not in ('approved', 'partial') or no is not null), check (state <> 'refused' or reason is not null), check (bearer is distinct from 'patient' or (told is not null and told_at is not null)), check ((told is null) = (told_at is null)),   -- nothing moves to the patient before he was told
  check (num_nonnulls(cancelled_by, cancelled_at, cancel_reason) in (0, 3))
);
create unique index approvals_one_stay on hospital_claims.approvals(account_id) where scope = 'stay' and cancelled_at is null and state <> 'refused';
create unique index approvals_one_open_extend on hospital_claims.approvals(account_id) where scope = 'extend' and cancelled_at is null and state = 'waiting';
create unique index approvals_one_open_implant on hospital_claims.approvals(op_item) where cancelled_at is null and state = 'waiting';
create index approvals_account on hospital_claims.approvals(account_id, n);
-- an implant that was used and refused: who bears it, decided by patient accounts
create table hospital_claims.rulings (
  op_item uuid primary key references hospital.op_items(id), branch_id uuid not null, account_id uuid not null, bearer text not null check (bearer in ('patient', 'hospital')), told text check (told in ('patient', 'companion')), told_at timestamptz,
  reason text not null check (length(btrim(reason)) between 3 and 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), check ((bearer = 'patient') = (told is not null)), check ((told is null) = (told_at is null))
);
create table hospital_claims.claims (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, bill_id uuid not null unique, account_id uuid not null unique, no text not null, payer_id integer, at timestamptz not null default now(),
  sent_by uuid references public.admins(id), sent_at timestamptz, sent_no text check (length(sent_no) <= 60), amount numeric(12,2) check (amount > 0),          -- amount = what was asked for when it was sent
  answered_by uuid references public.admins(id), answered_at timestamptz, answer_no text check (length(answer_no) <= 60), answer_file uuid,
  unique (branch_id, no), unique (id, branch_id), foreign key (bill_id, branch_id) references hospital_bill.bills(id, branch_id), foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), foreign key (payer_id, branch_id) references hospital_claims.payers(id, branch_id),
  foreign key (answer_file, branch_id) references hospital_bill.files(id, branch_id), check (num_nonnulls(sent_by, sent_at, sent_no, amount) in (0, 4)), check (num_nonnulls(answered_by, answered_at, answer_no) in (0, 3)), check (answered_at is null or sent_at is not null)
);
create table hospital_claims.papers (
  id bigint generated always as identity primary key, branch_id uuid not null, claim_id uuid not null, kind text not null check (kind in ('approval', 'report', 'results', 'operation', 'other')), file_id uuid not null, by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, foreign key (claim_id, branch_id) references hospital_claims.claims(id, branch_id), foreign key (file_id, branch_id) references hospital_bill.files(id, branch_id), check ((ended_by is null) = (ended_at is null))
);
create index papers_claim on hospital_claims.papers(claim_id);
-- the three reviews, in order. ok = false is a return: what came before it counts no more
create table hospital_claims.reviews (
  id bigint generated always as identity primary key, branch_id uuid not null, claim_id uuid not null, step text not null check (step in ('medical', 'accounts', 'head')), ok boolean not null,
  diagnosis text not null default '' check (length(diagnosis) <= 500), code text not null default '' check (length(code) <= 40), op_code text not null default '' check (length(op_code) <= 40), note text not null default '' check (length(note) <= 500),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), foreign key (claim_id, branch_id) references hospital_claims.claims(id, branch_id), check (ok or length(btrim(note)) >= 3), check (step <> 'medical' or not ok or length(btrim(diagnosis)) >= 2)
);
create index reviews_claim on hospital_claims.reviews(claim_id, id desc);
-- what the payer refused, by item. A row that is answered again or split is closed and the next one holds what is left
create table hospital_claims.refusals (
  id bigint generated always as identity primary key, branch_id uuid not null, claim_id uuid not null, after_id bigint references hospital_claims.refusals(id), bill_line_id bigint references hospital_bill.bill_lines(id), name text not null check (length(btrim(name)) between 2 and 200),
  amount numeric(12,2) not null check (amount > 0), why text not null check (why in ('paper', 'cover', 'limit', 'other')), note text not null default '' check (length(note) <= 500), act text not null check (act in ('reply', 'accept')),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), reply_until timestamptz, replied_by uuid references public.admins(id), replied_at timestamptz, reply_note text check (length(reply_note) <= 500), reply_file uuid,
  ok boolean, decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text check (length(decide_note) <= 500), closed_at timestamptz,
  foreign key (claim_id, branch_id) references hospital_claims.claims(id, branch_id), foreign key (reply_file, branch_id) references hospital_bill.files(id, branch_id), check (num_nonnulls(ok, decided_by, decided_at) in (0, 3)), check (decided_by <> by_id), check (ok is null or act = 'accept'), check ((replied_by is null) = (replied_at is null)), check (why <> 'other' or length(btrim(note)) >= 3)
);
create index refusals_claim on hospital_claims.refusals(claim_id);
-- what the payer paid. A record: no safe is touched
create table hospital_claims.money (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, claim_id uuid not null, amount numeric(12,2) not null check (amount > 0), method text not null check (method in ('cash', 'transfer', 'cheque')), receipt_no text not null check (length(btrim(receipt_no)) between 1 and 60),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), cancelled_by uuid references public.admins(id), cancelled_at timestamptz, cancel_reason text check (length(btrim(cancel_reason)) between 3 and 500),
  foreign key (claim_id, branch_id) references hospital_claims.claims(id, branch_id), check (num_nonnulls(cancelled_by, cancelled_at, cancel_reason) in (0, 3))
);
create unique index money_receipt on hospital_claims.money(branch_id, receipt_no) where cancelled_at is null;
create table hospital_claims.audit (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital_claims.branches(branch_id), account_id uuid, payer_id integer, at timestamptz not null default now(), actor_id uuid references public.admins(id), action text not null, what jsonb not null default '{}', reason text not null default ''
);
create index audit_account on hospital_claims.audit(account_id, id desc);
alter table hospital_claims.branches enable row level security;
alter table hospital_claims.payers enable row level security;
alter table hospital_claims.terms enable row level security;
alter table hospital_claims.approvals enable row level security;
alter table hospital_claims.rulings enable row level security;
alter table hospital_claims.claims enable row level security;
alter table hospital_claims.papers enable row level security;
alter table hospital_claims.reviews enable row level security;
alter table hospital_claims.refusals enable row level security;
alter table hospital_claims.money enable row level security;
alter table hospital_claims.audit enable row level security;
revoke all on hospital_claims.branches, hospital_claims.payers, hospital_claims.terms, hospital_claims.approvals, hospital_claims.rulings, hospital_claims.claims, hospital_claims.papers, hospital_claims.reviews, hospital_claims.refusals, hospital_claims.money, hospital_claims.audit from public, anon, authenticated;

-- nothing is deleted and nothing written changes, whoever writes: an answer is written once, in the columns that wait for it
create function hospital_claims.keep() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare n jsonb;
begin
  if tg_op = 'DELETE' then raise exception 'لا يُحذف شيء من الموافقات والمطالبات'; end if; n := to_jsonb(new);
  if exists (select 1 from jsonb_each(to_jsonb(old)) x where n->x.key is distinct from x.value and not (coalesce(x.key = any(tg_argv), false) and (x.value = 'null'::jsonb or (x.key = 'state' and x.value = '"waiting"'::jsonb)))) then raise exception 'لا يتغير ما سُجِّل. ألغِ السجل بسبب، ثم سجّل الصحيح'; end if;
  return new;
end $$;
create trigger keep before update or delete on hospital_claims.payers for each row execute function hospital_claims.keep();
create trigger keep before update or delete on hospital_claims.terms for each row execute function hospital_claims.keep('ok', 'decided_by', 'decided_at', 'decide_note');
create trigger keep before update or delete on hospital_claims.approvals for each row execute function hospital_claims.keep('state', 'payer_id', 'no', 'amount', 'days', 'share', 'cap', 'class_id', 'until', 'file_id', 'reason', 'bearer', 'told', 'told_at', 'replied_by', 'replied_at', 'cancelled_by', 'cancelled_at', 'cancel_reason');
create trigger keep before update or delete on hospital_claims.rulings for each row execute function hospital_claims.keep();
create trigger keep before update or delete on hospital_claims.claims for each row execute function hospital_claims.keep('payer_id', 'sent_by', 'sent_at', 'sent_no', 'amount', 'answered_by', 'answered_at', 'answer_no', 'answer_file');
create trigger keep before update or delete on hospital_claims.papers for each row execute function hospital_claims.keep('ended_by', 'ended_at');
create trigger keep before update or delete on hospital_claims.reviews for each row execute function hospital_claims.keep();
create trigger keep before update or delete on hospital_claims.refusals for each row execute function hospital_claims.keep('replied_by', 'replied_at', 'reply_note', 'reply_file', 'ok', 'decided_by', 'decided_at', 'decide_note', 'closed_at');
create trigger keep before update or delete on hospital_claims.money for each row execute function hospital_claims.keep('cancelled_by', 'cancelled_at', 'cancel_reason');
create trigger keep before update or delete on hospital_claims.audit for each row execute function hospital_claims.keep();
create function hospital_claims.log(p_branch uuid, p_account uuid, p_payer integer, p_me uuid, p_action text, p_what jsonb default '{}', p_reason text default '') returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital_claims.audit(branch_id, account_id, payer_id, actor_id, action, what, reason) values (p_branch, p_account, p_payer, p_me, p_action, jsonb_strip_nulls(p_what), coalesce(p_reason, '')) $$;

-- ───────────────────────── who ─────────────────────────
create function hospital_claims.is_on(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from hospital_claims.branches where branch_id = p_branch and claims_on) and hospital_bill.is_on(p_branch) $$;
-- theatre_approvals = the office of medical approvals: the duty that the operations already use for the payer's answer on an implant
create function hospital_claims.duty_codes() returns text[] language sql immutable set search_path = pg_catalog as $$ select array['theatre_approvals', 'patient_accounts', 'claim_reviewer', 'hospital_cash', 'patient_accounts_head'] $$;
-- THE door, as in the bill. p_duties null = any of them (reading). Who may approve: hospital_bill.approves(), one rule for both
create function hospital_claims.access(p_branch uuid, p_duties text[] default null) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d text[] := coalesce(p_duties, hospital_claims.duty_codes()); head boolean;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is null or not public.can_see_branch(p_branch) or not hospital_claims.is_on(p_branch) then raise exception 'الموافقات والمطالبات غير متاحة في هذا الفرع' using errcode = '42501'; end if;
  head := 'patient_accounts_head' = any(d) and hospital_bill.approves(p_branch);
  if not hospital.has_duty(p_branch, d) and not head then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
  if not public.patient_branch_ok(p_branch) and not (head and not public.has_role('super_admin') and public.has_role('financial_manager')) then raise exception 'اختر المستشفى من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  return me;
end $$;
create function public.hospital_claims_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar) order by l.sort, l.name_ar), '[]') from hospital_claims.branches b join clinic_finance.branch_list l on l.id = b.branch_id
    where hospital_claims.is_on(b.branch_id) and public.can_see_branch(b.branch_id) and (hospital.has_duty(b.branch_id, hospital_claims.duty_codes()) or hospital_bill.approves(b.branch_id)));
end $$;
create function hospital_claims.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', c.setup_mode, 'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('office', hospital.has_duty(p_branch, array['theatre_approvals']), 'accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'medical', hospital.has_duty(p_branch, array['claim_reviewer']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']),
      'approve', hospital_bill.approves(p_branch), 'setup', public.has_role('super_admin')), 'head_filled', hospital_bill.head_filled(p_branch), 'blind', not public.patient_branch_ok(p_branch))
    from case_file.branches c join inpatient.settings i on i.branch_id = c.branch_id join clinic_finance.branch_list l on l.id = c.branch_id where c.branch_id = p_branch $$;

-- ───────────────────────── payers and their instructions ─────────────────────────
create function hospital_claims.terms_json(t hospital_claims.terms) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when t.id is not null then jsonb_build_object('id', t.id, 'payer_id', t.payer_id, 'price_list', t.price_list, 'share', t.share, 'cap', t.cap, 'class_id', t.class_id, 'class', (select name from case_file.classes where id = t.class_id), 'fee', t.fee, 'needs', t.needs, 'alert_percent', t.alert_percent, 'send_days', t.send_days, 'reply_hours', t.reply_hours, 'pay_days', t.pay_days,
    'by', hospital.who(t.by_id), 'mine', t.by_id = public.my_admin_id(), 'at', t.at, 'ok', t.ok, 'decided_by', hospital.who(t.decided_by), 'decided_at', t.decided_at, 'decide_note', t.decide_note) end $$;
create function hospital_claims.terms_of(p_payer integer) returns hospital_claims.terms language sql stable security definer set search_path = pg_catalog, public as $$
  select t from hospital_claims.terms t where t.payer_id = p_payer and t.ok order by t.id desc limit 1 $$;
create function hospital_claims.payers_json(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'terms', hospital_claims.terms_json(hospital_claims.terms_of(p.id)), 'waiting', (select hospital_claims.terms_json(t) from hospital_claims.terms t where t.payer_id = p.id and t.ok is null),
      'refused', (select hospital_claims.terms_json(t) from hospital_claims.terms t where t.payer_id = p.id and t.ok = false and not exists (select 1 from hospital_claims.terms u where u.payer_id = p.id and u.id > t.id) )) order by p.name), '[]') from hospital_claims.payers p where p.branch_id = p_branch $$;

-- ───────────────────────── approvals ─────────────────────────
-- what the payer approved for an account: the letter of the stay, its extensions, and the amounts of the single items. No amount in the letter = no limit by amount; the same for the days
create function hospital_claims.allowed(p_account uuid) returns table (amount numeric, days integer, payer_id integer, n bigint) language sql stable security definer set search_path = pg_catalog, public as $$
  select case when bool_or(scope = 'stay' and q.amount is not null) then sum(q.amount) end, case when bool_or(scope = 'stay' and q.days is not null) then sum(q.days)::int end, max(q.payer_id) filter (where scope = 'stay'), count(*) filter (where scope = 'stay')
    from hospital_claims.approvals q where q.account_id = p_account and q.state in ('approved', 'partial') and q.cancelled_at is null $$;
-- the limit of the account is what is approved here, and nothing typed beside it
create function hospital_claims.limit_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare x record;
begin
  if (new.limit_amount, new.limit_days) is not distinct from (old.limit_amount, old.limit_days) or not hospital_claims.is_on(new.branch_id) then return new; end if;
  select * into x from hospital_claims.allowed(new.id);
  if x.n = 0 and not exists (select 1 from hospital_claims.approvals where account_id = new.id and scope = 'stay') then return new; end if;   -- nothing was written here for this account: as it was
  if (new.limit_amount, new.limit_days) is distinct from (x.amount, x.days) then raise exception 'حد الموافقة يُقرأ من شاشة «الموافقات والمطالبات»: سجّل الموافقة أو التمديد هناك'; end if;
  return new;
end $$;
create trigger hospital_claims_limit before update of limit_amount, limit_days on case_file.accounts for each row execute function hospital_claims.limit_guard();
create function hospital_claims.apply(p_account uuid, p_me uuid, p_share numeric default null) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; x record; was jsonb; s numeric;
begin
  if not exists (select 1 from hospital_claims.approvals where account_id = p_account and scope = 'stay') then return; end if;   -- no letter for the stay was written here: the case file keeps what it has
  select * into strict a from case_file.accounts where id = p_account for update; select * into x from hospital_claims.allowed(p_account); s := coalesce(100 - p_share, a.payer_share);
  if (a.limit_amount, a.limit_days, a.payer_share) is not distinct from (x.amount, x.days, s) then return; end if;
  was := jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days);
  update case_file.accounts set limit_amount = x.amount, limit_days = x.days, payer_share = s where id = a.id returning * into a;
  perform case_file.log(a, p_me, 'terms', was, jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days), 'من الموافقات المسجلة');
end $$;
-- the implants of the operations: a row for each that needs the payer, and the answer that was recorded in the operations' own screen
create function hospital_claims.pull(p_branch uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare i record; q hospital_claims.approvals;
begin
  perform pg_advisory_xact_lock(hashtext('hospital_claims.pull'), hashtext(p_branch::text));
  for i in select x.*, a.id account, o.no op_no from hospital.op_items x join hospital.operations o on o.id = x.op_id join case_file.accounts a on a.stay_id = o.stay_id join inpatient.stays y on y.id = o.stay_id
      where x.branch_id = p_branch and x.needs_payer and (y.ended_at is null or y.ended_at > now() - interval '3 days') order by x.n loop
    select * into q from hospital_claims.approvals where op_item = i.id and cancelled_at is null order by n desc limit 1;
    if i.dropped_at is not null then
      if q.id is not null and q.state = 'waiting' then update hospital_claims.approvals set cancelled_by = i.dropped_by, cancelled_at = i.dropped_at, cancel_reason = 'أُلغي الصنف في العملية' where id = q.id; end if; continue;
    end if;
    if q.id is null or (q.state = 'refused' and i.payer_state = 'approved') then
      insert into hospital_claims.approvals(branch_id, account_id, payer_id, scope, item, op_item, again_of, by_id, at, ask_note) values (p_branch, i.account, (select u.payer_id from hospital_claims.allowed(i.account) u), 'item', i.name, i.id, q.id, i.by_id, i.at, 'عملية ' || i.op_no) returning * into q;
    end if;
    if q.state = 'waiting' and i.payer_state <> 'waiting' and (q.again_of is null or i.payer_state = 'approved' or i.payer_at > q.at) then
      update hospital_claims.approvals set state = i.payer_state, no = nullif(btrim(i.payer_no), ''), reason = case when i.payer_state = 'refused' then case when length(btrim(i.payer_note)) >= 3 then i.payer_note else 'رفضت الجهة' end end, replied_by = coalesce(i.payer_by, i.by_id), replied_at = coalesce(i.payer_at, now()) where id = q.id;
    end if;
  end loop;
end $$;
create function hospital_claims.approval_json(q hospital_claims.approvals) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'account', q.account_id, 'payer_id', q.payer_id, 'payer', (select name from hospital_claims.payers where id = q.payer_id), 'scope', q.scope, 'item', q.item, 'implant', q.op_item is not null, 'again', q.again_of is not null, 'why', q.why, 'ask_no', q.ask_no, 'ask_amount', q.ask_amount, 'ask_days', q.ask_days, 'ask_note', q.ask_note, 'ask_file', q.ask_file,
    'by', hospital.who(q.by_id), 'at', q.at, 'state', q.state, 'no', q.no, 'amount', q.amount, 'days', q.days, 'share', q.share, 'cap', q.cap, 'class', (select name from case_file.classes where id = q.class_id), 'until', q.until, 'file', q.file_id, 'reason', q.reason, 'bearer', q.bearer, 'told', q.told, 'told_at', q.told_at,
    'replied_by', hospital.who(q.replied_by), 'replied_at', q.replied_at, 'cancelled_by', hospital.who(q.cancelled_by), 'cancelled_at', q.cancelled_at, 'cancel_reason', q.cancel_reason,
    -- an implant that was used and refused, and nobody decided yet
    'used', coalesce(i.used, 0) > 0, 'closed', i.closed, 'ruling', (select jsonb_build_object('bearer', r.bearer, 'told', r.told, 'told_at', r.told_at, 'reason', r.reason, 'by', hospital.who(r.by_id), 'at', r.at) from hospital_claims.rulings r where r.op_item = q.op_item),
    'rule', q.state = 'refused' and q.cancelled_at is null and coalesce(i.used, 0) > 0 and i.payer_state = 'refused' and not exists (select 1 from hospital_claims.rulings r where r.op_item = q.op_item))
    from (select 1) z left join lateral (select x.used, x.payer_state, o.closed_at is not null closed from hospital.op_items x join hospital.operations o on o.id = x.op_id where x.id = q.op_item) i on true $$;
-- one patient in the list of approvals
create function hospital_claims.stay_row(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital_bill.stay_row(y) || jsonb_build_object('account', a.id, 'is_test', a.is_test, 'limit', a.limit_amount, 'limit_days', a.limit_days, 'used', s.j->'payer', 'days', s.j->'days', 'percent', s.j->'used', 'alert_percent', m.p, 'alert', coalesce((s.j->>'used')::numeric >= m.p, false), 'share', a.payer_share, 'unpriced', s.j->'unpriced',
      'approval', case when q.id is not null then hospital_claims.approval_json(q) end, 'payer', coalesce(v.name, nullif(y.source_name, '')), 'payer_id', q.payer_id, 'until', q.until, 'expired', q.until < hospital.day(now()), 'terms_ok', (hospital_claims.terms_of(q.payer_id)).id is not null, 'billed', exists (select 1 from hospital_bill.bills b where b.stay_id = y.id),
      'over_cap', case when q.cap is not null and (s.j->>'patient_covered')::numeric > q.cap then (s.j->>'patient_covered')::numeric end,
      'waiting', (select coalesce(jsonb_agg(hospital_claims.approval_json(w) order by w.n), '[]') from hospital_claims.approvals w where w.account_id = a.id and w.cancelled_at is null and w.state = 'waiting'),
      'rulings', (select count(*) from hospital_claims.approvals w where w.account_id = a.id and (hospital_claims.approval_json(w)->>'rule')::boolean))
    from inpatient.stays y cross join lateral (select case_file.sums(a) || jsonb_build_object('patient_covered', (select coalesce(sum(x.patient), 0) from case_file.parts(a) x join case_file.lines l on l.id = x.id where l.bearer = 'coverage')) j) s
      left join hospital_claims.approvals q on q.account_id = a.id and q.scope = 'stay' and q.cancelled_at is null and q.state in ('approved', 'partial') left join hospital_claims.payers v on v.id = q.payer_id
      cross join lateral (select coalesce((hospital_claims.terms_of(q.payer_id)).alert_percent, (select alert_percent from case_file.branches where branch_id = a.branch_id)) p) m where y.id = a.stay_id $$;

-- ───────────────────────── claims ─────────────────────────
-- a claim for each bill with a payer's part, once the patient left
create function hospital_claims.open_claims(p_branch uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare b hospital_bill.bills;
begin
  for b in select z.* from hospital_bill.bills z join inpatient.stays y on y.id = z.stay_id where z.branch_id = p_branch and y.ended_at is not null and not exists (select 1 from hospital_claims.claims c where c.bill_id = z.id) order by z.at loop
    if (hospital_bill.now_sums(b)->>'payer')::numeric > 0 then
      insert into hospital_claims.claims(branch_id, bill_id, account_id, no, payer_id) values (p_branch, b.id, b.account_id, hospital.next_no(p_branch, 'claim', 'م-'), (select x.payer_id from hospital_claims.allowed(b.account_id) x)) on conflict do nothing;
    end if;
  end loop;
end $$;
-- the papers a claim needs: the bill is ready by itself, the letters of the payer come from the approvals, the rest is attached. Results and the operation's report only when the bill has them
create function hospital_claims.papers_json(c hospital_claims.claims) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with f as (select p.kind, jsonb_agg(jsonb_build_object('id', p.id, 'file', p.file_id, 'by', hospital.who(p.by_id), 'at', p.at) order by p.id) j from hospital_claims.papers p where p.claim_id = c.id and p.ended_at is null group by p.kind),
    w as (select coalesce(jsonb_agg(jsonb_build_object('file', q.file_id, 'by', hospital.who(q.replied_by), 'at', q.replied_at) order by q.n), '[]') j from hospital_claims.approvals q where q.account_id = c.account_id and q.file_id is not null and q.state in ('approved', 'partial') and q.cancelled_at is null),
    k as (select exists (select 1 from hospital_bill.bill_lines l where l.bill_id = c.bill_id and l.grp in ('lab', 'radiology') and l.amount > 0) results, exists (select 1 from hospital_bill.bill_lines l where l.bill_id = c.bill_id and l.grp = 'theatre' and l.amount > 0) operation)
  select jsonb_agg(jsonb_build_object('k', d.k, 't', d.t, 'need', d.need, 'auto', d.k = 'bill', 'ok', d.k = 'bill' or f.j is not null or (d.k = 'approval' and w.j <> '[]'), 'files', coalesce(f.j, '[]') || case when d.k = 'approval' then w.j else '[]' end) order by d.n)
    from k cross join w cross join lateral (values (1, 'bill', 'الفاتورة، نسخة الجهة', true), (2, 'approval', 'الموافقة والتمديد', true), (3, 'report', 'تقرير الخروج الطبي', true), (4, 'results', 'نتائج التحاليل والأشعة', k.results), (5, 'operation', 'تقرير العملية', k.operation), (6, 'other', 'مستند آخر', false)) d(n, k, t, need) left join f on f.kind = d.k
   where d.need or f.j is not null or d.k = 'other' $$;
-- a review counts while no return came after it, and while the payer's part is what it was reviewed on
create function hospital_claims.review(c hospital_claims.claims, p_step text) returns hospital_claims.reviews language sql stable security definer set search_path = pg_catalog, public as $$
  select r from hospital_claims.reviews r where r.claim_id = c.id and r.step = p_step and r.ok and r.id > coalesce((select max(x.id) from hospital_claims.reviews x where x.claim_id = c.id and not x.ok), 0) order by r.id desc limit 1 $$;
create function hospital_claims.claim_sums(c hospital_claims.claims) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('asked', q.v, 'refused', r.open, 'lost', r.lost, 'accepted', case when c.answered_at is not null then q.v - r.open - r.lost end, 'got', m.v, 'left', q.v - r.lost - m.v, 'bill_now', b.v)
    from (select (hospital_bill.now_sums(z)->>'payer')::numeric v from hospital_bill.bills z where z.id = c.bill_id) b, lateral (select coalesce(c.amount, b.v) v) q,
      (select coalesce(sum(x.amount) filter (where x.ok is not true), 0) open, coalesce(sum(x.amount) filter (where x.ok), 0) lost from hospital_claims.refusals x where x.claim_id = c.id and x.closed_at is null) r, (select coalesce(sum(x.amount), 0) v from hospital_claims.money x where x.claim_id = c.id and x.cancelled_at is null) m $$;
create function hospital_claims.refusal_json(r hospital_claims.refusals) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', r.id, 'after', r.after_id, 'name', r.name, 'amount', r.amount, 'why', r.why, 'note', r.note, 'act', r.act, 'by', hospital.who(r.by_id), 'mine', r.by_id = public.my_admin_id(), 'at', r.at, 'until', r.reply_until, 'replied_by', hospital.who(r.replied_by), 'replied_at', r.replied_at, 'reply_note', r.reply_note, 'reply_file', r.reply_file,
    'ok', r.ok, 'decided_by', hospital.who(r.decided_by), 'decided_at', r.decided_at, 'decide_note', r.decide_note, 'closed_at', r.closed_at) $$;
-- where a claim stands: payer · papers · medical · accounts · head · send · sent · refused · accept · replied · pay · done
create function hospital_claims.claim_state(c hospital_claims.claims) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s jsonb;
begin
  if c.sent_at is null then
    return case when c.payer_id is null then 'payer' when exists (select 1 from jsonb_array_elements(hospital_claims.papers_json(c)) x where (x->>'need')::boolean and not (x->>'ok')::boolean) then 'papers'
      when (hospital_claims.review(c, 'medical')).id is null then 'medical' when (hospital_claims.review(c, 'accounts')).id is null then 'accounts' when (hospital_claims.review(c, 'head')).id is null then 'head' else 'send' end;
  end if;
  if c.answered_at is null then return 'sent'; end if;
  if exists (select 1 from hospital_claims.refusals r where r.claim_id = c.id and r.closed_at is null and r.act = 'reply' and r.replied_at is null) then return 'refused'; end if;
  if exists (select 1 from hospital_claims.refusals r where r.claim_id = c.id and r.closed_at is null and r.act = 'accept' and r.ok is null) then return 'accept'; end if;
  if exists (select 1 from hospital_claims.refusals r where r.claim_id = c.id and r.closed_at is null and r.act = 'reply') then return 'replied'; end if;
  s := hospital_claims.claim_sums(c); return case when (s->>'left')::numeric > 0 then 'pay' else 'done' end;
end $$;
-- a claim in the list. p_open = false: the financial manager standing in, no patient
create function hospital_claims.claim_row(c hospital_claims.claims, p_open boolean) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', c.id, 'no', c.no, 'bill', b.no, 'state', hospital_claims.claim_state(c), 'sums', hospital_claims.claim_sums(c), 'payer_id', c.payer_id, 'payer', v.name, 'terms_ok', t.id is not null, 'left_at', y.ended_at, 'send_by', hospital.day(y.ended_at) + t.send_days, 'sent_at', c.sent_at, 'sent_no', c.sent_no, 'pay_by', hospital.day(c.sent_at) + t.pay_days, 'answered_at', c.answered_at,
      'missing', (select count(*) from jsonb_array_elements(hospital_claims.papers_json(c)) x where (x->>'need')::boolean and not (x->>'ok')::boolean), 'reply_by', (select min(r.reply_until) from hospital_claims.refusals r where r.claim_id = c.id and r.closed_at is null and r.act = 'reply' and r.replied_at is null),
      'got_at', (select max(m.at) from hospital_claims.money m where m.claim_id = c.id and m.cancelled_at is null), 'reviewer_mine', coalesce((hospital_claims.review(c, 'accounts')).by_id = public.my_admin_id(), false))
      || case when p_open then jsonb_build_object('patient', b.about->>'patient', 'file_no', b.about->>'file_no', 'started_at', y.started_at, 'is_test', b.is_test) else '{}' end
    from hospital_bill.bills b join inpatient.stays y on y.id = b.stay_id left join hospital_claims.payers v on v.id = c.payer_id left join lateral (select (hospital_claims.terms_of(c.payer_id)).*) t on true where b.id = c.bill_id $$;

-- ───────────────────────── reading ─────────────────────────
-- an amount is not shown to the medical reviewer, and the cash sees only the claims that wait for money or were collected
create function hospital_claims.board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b jsonb := hospital_claims.head(p_branch); c jsonb := b->'can'; v_open boolean := not (b->>'blind')::boolean; v_staff boolean; v_money boolean;
begin
  v_staff := v_open and ((c->>'office')::boolean or (c->>'accounts')::boolean or ((c->>'approve')::boolean)); v_money := (c->>'accounts')::boolean or (c->>'approve')::boolean or (c->>'cash')::boolean;
  b := b || jsonb_build_object('stays', '[]'::jsonb, 'claims', '[]'::jsonb, 'payers', case when v_staff or (c->>'approve')::boolean then hospital_claims.payers_json(p_branch) else '[]' end, 'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'name', k.name) order by k.id), '[]') from case_file.classes k where k.branch_id = p_branch and k.active));
  if v_staff then b := b || jsonb_build_object('stays', (select coalesce(jsonb_agg(hospital_claims.stay_row(a) order by y.started_at desc, a.id), '[]') from case_file.accounts a join inpatient.stays y on y.id = a.stay_id where a.branch_id = p_branch and y.payer <> 'cash' and (y.ended_at is null or exists (select 1 from hospital_claims.approvals q where q.account_id = a.id and q.cancelled_at is null and q.state = 'waiting')))); end if;
  if v_open and ((c->>'accounts')::boolean or (c->>'approve')::boolean or (c->>'medical')::boolean or (c->>'cash')::boolean) then
    b := b || jsonb_build_object('claims', (select coalesce(jsonb_agg(case when v_money then x.j else x.j - 'sums' end order by x.at desc), '[]') from (select c2.at, hospital_claims.claim_row(c2, true) j from hospital_claims.claims c2 where c2.branch_id = p_branch) x
      where ((c->>'accounts')::boolean or (c->>'approve')::boolean or ((c->>'medical')::boolean and x.j->>'state' in ('papers', 'medical', 'accounts', 'head', 'send')) or ((c->>'cash')::boolean and x.j->>'state' not in ('payer', 'papers', 'medical', 'accounts', 'head', 'send', 'sent'))) and (x.j->>'state' <> 'done' or x.at > now() - interval '90 days')));
  end if;
  if (c->>'approve')::boolean then b := b || jsonb_build_object('asks', jsonb_build_object(
      'terms', (select coalesce(jsonb_agg(hospital_claims.terms_json(t) || jsonb_build_object('payer', p.name, 'now', hospital_claims.terms_json(hospital_claims.terms_of(p.id))) order by t.id), '[]') from hospital_claims.terms t join hospital_claims.payers p on p.id = t.payer_id where t.branch_id = p_branch and t.ok is null),
      'claims', (select coalesce(jsonb_agg(hospital_claims.claim_row(c2, v_open) order by c2.at), '[]') from hospital_claims.claims c2 where c2.branch_id = p_branch and hospital_claims.claim_state(c2) = 'head'),
      'refusals', (select coalesce(jsonb_agg(hospital_claims.refusal_json(r) || jsonb_build_object('claim', c2.id, 'no', c2.no, 'payer', p.name, 'patient', case when v_open then z.about->>'patient' end) order by r.id), '[]') from hospital_claims.refusals r join hospital_claims.claims c2 on c2.id = r.claim_id join hospital_bill.bills z on z.id = c2.bill_id left join hospital_claims.payers p on p.id = c2.payer_id where r.branch_id = p_branch and r.act = 'accept' and r.ok is null and r.closed_at is null))); end if;
  return b;
end $$;
create function hospital_claims.log_json(p_account uuid, p_kinds text[]) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'what', u.what, 'reason', u.reason) order by u.id desc), '[]') from (select * from hospital_claims.audit where account_id = p_account and action = any(p_kinds) order by id desc limit 60) u $$;
create function hospital_claims.stay_one(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital_claims.stay_row(a) || jsonb_build_object('kind', 'stay', 'rows', (select coalesce(jsonb_agg(hospital_claims.approval_json(q) order by q.n desc), '[]') from hospital_claims.approvals q where q.account_id = a.id),
    'cover', (select coalesce(jsonb_agg(jsonb_build_object('grp', g.grp, 'covered', g.p > 0, 'part', g.q > 0) order by g.grp), '[]') from (select i.grp, coalesce(sum(i.payer), 0) p, coalesce(sum(i.patient), 0) q from hospital_bill.items(a) i where i.amount is distinct from 0 group by i.grp) g),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name) order by l.id), '[]') from case_file.lines l where l.account_id = a.id and l.state = 'on' and not l.reversed and l.reverses is null and l.corrects is null and l.bearer = 'coverage' and l.source <> 'day'),
    'terms', hospital_claims.terms_json(hospital_claims.terms_of((select payer_id from hospital_claims.allowed(a.id)))), 'log', hospital_claims.log_json(a.id, array['approve', 'ask', 'reply', 'cancel', 'rule'])) $$;
create function hospital_claims.claim_one(c hospital_claims.claims, p_money boolean) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_money then x.j else x.j - 'sums' - 'total' - 'patient_part' - 'refusals' - 'money' - 'lines' - 'bill_late' end from (select hospital_claims.claim_row(c, true) || jsonb_build_object('kind', 'claim', 'total', (s.j->>'total')::numeric, 'patient_part', (s.j->>'patient')::numeric, 'papers', hospital_claims.papers_json(c), 'account', c.account_id, 'stay', b.stay_id, 'answer_no', c.answer_no, 'answer_file', c.answer_file,
      'bill_late', (s.j->>'waiting')::int > 0 or hospital_bill.late(b) <> '[]',
      'medical', (select jsonb_build_object('diagnosis', r.diagnosis, 'code', r.code, 'op_code', r.op_code, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) from hospital_claims.reviews r where r.id = (hospital_claims.review(c, 'medical')).id),
      'accounts', (select jsonb_build_object('by', hospital.who(r.by_id), 'at', r.at, 'note', r.note) from hospital_claims.reviews r where r.id = (hospital_claims.review(c, 'accounts')).id), 'head', (select jsonb_build_object('by', hospital.who(r.by_id), 'at', r.at, 'note', r.note) from hospital_claims.reviews r where r.id = (hospital_claims.review(c, 'head')).id),
      'returned', (select jsonb_build_object('step', r.step, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) from hospital_claims.reviews r where r.claim_id = c.id and not r.ok and not exists (select 1 from hospital_claims.reviews n where n.claim_id = c.id and n.id > r.id) order by r.id desc limit 1),
      'refusals', (select coalesce(jsonb_agg(hospital_claims.refusal_json(r) order by r.id), '[]') from hospital_claims.refusals r where r.claim_id = c.id), 'money', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'amount', m.amount, 'method', m.method, 'receipt', m.receipt_no, 'by', hospital.who(m.by_id), 'at', m.at, 'cancelled_at', m.cancelled_at, 'cancelled_by', hospital.who(m.cancelled_by), 'cancel_reason', m.cancel_reason) order by m.at), '[]') from hospital_claims.money m where m.claim_id = c.id),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'payer', l.payer) order by l.id), '[]') from hospital_bill.bill_lines l where l.bill_id = c.bill_id and l.payer > 0), 'op', exists (select 1 from hospital_bill.bill_lines l where l.bill_id = c.bill_id and l.grp = 'theatre' and l.amount > 0),
      'log', hospital_claims.log_json(c.account_id, array['claim_payer', 'paper', 'paper_undo', 'medical', 'accounts', 'head', 'return', 'send', 'answer', 'refuse_reply', 'result', 'accept', 'accept_ok', 'accept_no', 'money', 'money_undo'])) j
    from hospital_bill.bills b cross join lateral (select hospital_bill.now_sums(b) j) s where b.id = c.bill_id) x $$;
create function hospital_claims.one(p_branch uuid, p_kind text, p_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; c hospital_claims.claims; x jsonb := hospital_claims.head(p_branch)->'can'; s text;
begin
  if not public.patient_branch_ok(p_branch) then raise exception 'لا تُفتح بيانات المريض من هذا الحساب' using errcode = '42501'; end if;
  if p_kind = 'stay' then
    if not ((x->>'office')::boolean or (x->>'accounts')::boolean or (x->>'approve')::boolean) then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
    select z.* into a from case_file.accounts z join inpatient.stays y on y.id = z.stay_id and y.payer <> 'cash' where z.stay_id = p_id and z.branch_id = p_branch; if not found then raise exception 'المريض غير موجود' using errcode = '42501'; end if; return hospital_claims.stay_one(a);
  end if;
  select * into c from hospital_claims.claims where id = p_id and branch_id = p_branch; if not found then raise exception 'المطالبة غير موجودة' using errcode = '42501'; end if; s := hospital_claims.claim_state(c);
  if not ((x->>'accounts')::boolean or (x->>'approve')::boolean or (x->>'medical')::boolean or ((x->>'cash')::boolean and s not in ('payer', 'papers', 'medical', 'accounts', 'head', 'send', 'sent'))) then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
  x := x || jsonb_build_object('m', (x->>'accounts')::boolean or (x->>'approve')::boolean or (x->>'cash')::boolean);
  return hospital_claims.claim_one(c, (x->>'m')::boolean) - case when (x->>'accounts')::boolean or (x->>'approve')::boolean or (x->>'medical')::boolean then '{}'::text[] else array['papers', 'medical', 'log'] end;   -- the cash sees no paper of the patient
end $$;
create function public.hospital_claims(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform hospital_claims.access(p_branch); perform case_file.sync_branch(p_branch); perform hospital_claims.pull(p_branch); perform hospital_claims.open_claims(p_branch); return hospital_claims.board(p_branch); end $$;
create function public.hospital_claims_one(p_branch uuid, p_kind text, p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin perform hospital_claims.access(p_branch); if p_kind = 'stay' then select id into v from case_file.accounts where stay_id = p_id and branch_id = p_branch; if found then perform case_file.sync(v); perform hospital_claims.pull(p_branch); end if; end if; return hospital_claims.one(p_branch, hospital.pick(p_kind, array['stay', 'claim'], 'اختر'), p_id); end $$;
-- a picture that belongs to an approval or a claim, for who works on them. Any other file of the bill is refused
create function public.hospital_claims_file(p_branch uuid, p_file uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f hospital_bill.files;
begin
  perform hospital_claims.access(p_branch, array['theatre_approvals', 'patient_accounts', 'claim_reviewer', 'patient_accounts_head']);
  if not public.patient_branch_ok(p_branch) then raise exception 'لا تُفتح بيانات المريض من هذا الحساب' using errcode = '42501'; end if;
  select z.* into f from hospital_bill.files z where z.id = p_file and z.branch_id = p_branch and (exists (select 1 from hospital_claims.approvals q where p_file in (q.ask_file, q.file_id))
    or (hospital.has_duty(p_branch, array['patient_accounts', 'claim_reviewer', 'patient_accounts_head']) and (exists (select 1 from hospital_claims.papers q where q.file_id = p_file) or exists (select 1 from hospital_claims.claims q where q.answer_file = p_file) or exists (select 1 from hospital_claims.refusals q where q.reply_file = p_file))));
  if not found then raise exception 'الصورة غير موجودة' using errcode = '42501'; end if;
  return jsonb_build_object('mime', f.mime, 'b64', translate(encode(f.bytes, 'base64'), E'\n', ''));
end $$;

-- ───────────────────────── writing ─────────────────────────
create function hospital_claims.told_at(p jsonb) returns timestamptz language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t timestamptz;
begin perform hospital.pick(p->>'told', array['patient', 'companion'], 'اختر من أُبلغ. لا ينتقل البند إلى المريض قبل إبلاغه'); t := inpatient.at(p->>'told_at'); if t > now() + interval '10 minutes' then raise exception 'وقت الإبلاغ لم يأت بعد'; end if; return least(t, now()); end $$;
create function public.hospital_claims_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
#variable_conflict use_variable
declare me uuid; a case_file.accounts; y inpatient.stays; q hospital_claims.approvals; x hospital_claims.approvals; c hospital_claims.claims; r hospital_claims.refusals; v hospital_claims.payers; tm hospital_claims.terms; b hospital_bill.bills; i record; s jsonb; w jsonb; k text; t text; f uuid; n numeric; m numeric; z numeric; d integer; dt date; ta timestamptz; billed boolean; spent numeric := 0; one jsonb := '{}';
begin
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'بيانات غير كاملة'; end if;
  me := hospital_claims.access(p_branch, case when p_action = 'payer_add' then array['theatre_approvals', 'patient_accounts'] when p_action in ('approve', 'ask', 'reply', 'cancel') then array['theatre_approvals'] when p_action = 'extend' then array['theatre_approvals', 'patient_accounts']
    when p_action = 'medical' then array['claim_reviewer'] when p_action in ('terms_decide', 'head', 'accept_decide') then array['patient_accounts_head'] when p_action in ('money', 'money_undo') then array['hospital_cash'] else array['patient_accounts'] end);

  -- ── payers ──
  if p_action = 'payer_add' then
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم الجهة'); if exists (select 1 from hospital_claims.payers where branch_id = p_branch and name = t) then raise exception 'الجهة مسجلة من قبل'; end if;
    insert into hospital_claims.payers(branch_id, name, by_id) values (p_branch, t, me) returning * into v; perform hospital_claims.log(p_branch, null, v.id, me, 'payer', jsonb_build_object('name', t));
  elsif p_action = 'terms' then
    select * into v from hospital_claims.payers where id::text = p->>'payer' and branch_id = p_branch for update; if not found then raise exception 'اختر الجهة'; end if;
    if exists (select 1 from hospital_claims.terms where payer_id = v.id and ok is null) then raise exception 'تعليمات هذه الجهة تنتظر الاعتماد'; end if;
    if jsonb_typeof(p->'needs') is distinct from 'array' then raise exception 'اختر ما يحتاج موافقة'; end if; foreach k in array array(select jsonb_array_elements_text(p->'needs')) loop perform hospital.pick(k, array['admission', 'operations', 'care', 'endoscopy', 'radiology', 'implants'], 'اختر ما يحتاج موافقة'); end loop;
    if coalesce(p->>'class_id', '') <> '' and not exists (select 1 from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch) then raise exception 'اختر الدرجة'; end if;
    foreach k in array array['alert_percent', 'send_days', 'reply_hours', 'pay_days'] loop if coalesce(btrim(p->>k), '') !~ '^\d*$' then raise exception 'اكتب أرقامًا صحيحة'; end if; end loop;
    insert into hospital_claims.terms(branch_id, payer_id, price_list, share, cap, class_id, fee, needs, alert_percent, send_days, reply_hours, pay_days, by_id) values (p_branch, v.id, left(btrim(coalesce(p->>'price_list', '')), 120),
      case when coalesce(btrim(p->>'share'), '') <> '' then round(hospital.num(p->>'share', 0, 100, 'اكتب تحمّل المريض من 0 إلى 100'), 2) end, case when coalesce(btrim(p->>'cap'), '') <> '' then round(hospital.num(p->>'cap', 0, 99999999, 'اكتب أقصى تحمّل بالأرقام'), 2) end, nullif(p->>'class_id', '')::int, case when coalesce(btrim(p->>'fee'), '') <> '' then round(hospital.num(p->>'fee', 0, 100, 'اكتب رسوم الخدمة من 0 إلى 100'), 2) end,
      array(select distinct e from jsonb_array_elements_text(p->'needs') e order by e), hospital.num(p->>'alert_percent', 1, 100, 'اكتب نسبة التنبيه من 1 إلى 100')::int, hospital.num(p->>'send_days', 1, 365, 'اكتب مهلة إرسال المطالبة بالأيام')::int, hospital.num(p->>'reply_hours', 1, 2160, 'اكتب مهلة الرد على المرفوض بالساعات')::int, case when coalesce(btrim(p->>'pay_days'), '') <> '' then hospital.num(p->>'pay_days', 1, 365, 'اكتب مدة السداد بالأيام')::int end, me);
    perform hospital_claims.log(p_branch, null, v.id, me, 'terms', jsonb_build_object('name', v.name));
  elsif p_action = 'terms_decide' then
    select * into tm from hospital_claims.terms where id::text = p->>'id' and branch_id = p_branch for update; if not found or tm.ok is not null then raise exception 'التعليمات لا تنتظر الاعتماد'; end if; if tm.by_id = me then raise exception 'يعتمد التعليمات شخص آخر غير من كتبها' using errcode = '42501'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if; if not (p->>'ok')::boolean then perform hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update hospital_claims.terms set ok = (p->>'ok')::boolean, decided_by = me, decided_at = now(), decide_note = left(btrim(coalesce(p->>'note', '')), 500) where id = tm.id; perform hospital_claims.log(p_branch, null, tm.payer_id, me, case when (p->>'ok')::boolean then 'terms_ok' else 'terms_no' end, '{}', p->>'note');

  -- ── approvals ──
  elsif p_action in ('approve', 'ask', 'extend', 'reply', 'cancel', 'rule') then
    select * into y from inpatient.stays where id::text = p->>'stay' and branch_id = p_branch for update; if not found then raise exception 'المريض غير موجود'; end if; if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة'; end if;
    perform case_file.sync_branch(p_branch); select * into a from case_file.accounts where stay_id = y.id for update; if not found then raise exception 'لا يوجد حساب لهذه الإقامة'; end if; perform hospital_claims.pull(p_branch);
    billed := exists (select 1 from hospital_bill.bills where stay_id = y.id);
    if p_action in ('reply', 'cancel', 'rule') then select * into q from hospital_claims.approvals where id::text = p->>'id' and account_id = a.id for update; if not found then raise exception 'الطلب غير موجود'; end if; if q.cancelled_at is not null then raise exception 'أُلغي هذا السجل'; end if; end if;
    if p_action in ('approve', 'ask') then
      if billed then raise exception 'صدرت الفاتورة. المتاح بعدها طلب تمديد'; end if;
      select * into v from hospital_claims.payers where id::text = p->>'payer' and branch_id = p_branch; if not found then raise exception 'اختر الجهة'; end if;
      k := (select u.payer_id from hospital_claims.allowed(a.id) u); if k is not null and k <> v.id::text then raise exception 'موافقة الإقامة على جهة أخرى'; end if; k := null;
    end if;

    if p_action in ('approve', 'reply') then                                 -- the payer's answer: written once
      if p_action = 'approve' then w := p; k := 'approved';
      else
        if q.state <> 'waiting' then raise exception 'سُجِّل رد الجهة من قبل'; end if; k := hospital.pick(p->>'answer', array['approved', 'partial', 'refused'], 'اختر رد الجهة');
      end if;
      t := hospital.pick(case when p_action = 'approve' then p->>'scope' else q.scope end, array['stay', 'item', 'extend'], 'اختر: الإقامة كلها أو بند معين');
      if k <> 'refused' then
        perform hospital.need(p->>'no', 1, 60, 'اكتب رقم الموافقة'); if jsonb_typeof(p->'picture') is distinct from 'object' then raise exception 'أرفق صورة الموافقة'; end if;
        if coalesce(btrim(p->>'amount'), '') <> '' then n := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ بالأرقام'), 2); end if;
        if coalesce(btrim(p->>'days'), '') <> '' then if p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if; d := (p->>'days')::int; end if;
        if t <> 'item' and n is null and d is null then raise exception 'اكتب الحد من خطاب الجهة: مبلغ أو أيام'; end if; if t = 'item' and d is not null then raise exception 'الأيام لموافقة الإقامة والتمديد فقط'; end if;
        if k = 'partial' and n is null and d is null then raise exception 'اكتب ما وافقت عليه الجهة'; end if;
        if k = 'partial' and ((q.ask_amount is not null and n > q.ask_amount) or (q.ask_days is not null and d > q.ask_days)) then raise exception 'الموافقة الجزئية لا تزيد على المطلوب'; end if;
        if t = 'extend' then select * into i from hospital_claims.allowed(a.id); if (n is not null and i.amount is null) or (d is not null and i.days is null) then raise exception '%', case when n is not null and i.amount is null then 'موافقة الإقامة بلا حد مبلغ، فلا يُزاد عليها مبلغ' else 'موافقة الإقامة بلا حد أيام، فلا تُزاد عليها أيام' end; end if; end if;
        if t = 'stay' and p_action = 'approve' then
          if exists (select 1 from hospital_claims.approvals where account_id = a.id and scope = 'stay' and cancelled_at is null and state <> 'refused') then raise exception 'توجد موافقة على هذه الإقامة. الزيادة بطلب تمديد'; end if;
          if coalesce(btrim(p->>'share'), '') <> '' then m := round(hospital.num(p->>'share', 0, 100, 'اكتب تحمّل المريض من 0 إلى 100'), 2); end if; if coalesce(btrim(p->>'cap'), '') <> '' then z := round(hospital.num(p->>'cap', 0, 99999999, 'اكتب أقصى تحمّل بالأرقام'), 2); end if;
          if coalesce(p->>'class_id', '') <> '' and not exists (select 1 from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch) then raise exception 'اختر الدرجة'; end if;
          if coalesce(p->>'until', '') <> '' then begin dt := (p->>'until')::date; exception when others then raise exception 'التاريخ غير صحيح'; end; if dt < hospital.day(y.started_at) then raise exception 'تاريخ السريان قبل دخول المريض'; end if; end if;
        end if;
        f := hospital_bill.file_add(p_branch, p->'picture', me);
      else
        perform hospital.need(p->>'reason', 3, 500, 'اكتب سبب الرفض'); if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); end if;
      end if;
      if p_action = 'approve' then
        if t = 'extend' then raise exception 'التمديد يبدأ بطلب'; end if;
        insert into hospital_claims.approvals(branch_id, account_id, payer_id, scope, item, by_id, state, no, amount, days, share, cap, class_id, until, file_id, replied_by, replied_at)
          values (p_branch, a.id, v.id, t, case when t = 'item' then hospital.need(p->>'item', 2, 200, 'اكتب البند') else '' end, me, 'approved', btrim(p->>'no'), n, d, m, z, case when t = 'stay' then nullif(p->>'class_id', '')::int end, dt, f, me, now()) returning * into q;
        if q.class_id is not null and q.class_id is distinct from (select o.class_id from hospital_bill.covers o where o.account_id = a.id order by o.id desc limit 1) then insert into hospital_bill.covers(branch_id, account_id, class_id, by_id) values (p_branch, a.id, q.class_id, me); end if;
        perform hospital_claims.apply(a.id, me, m);
      else
        t := null;
        if q.op_item is not null then                                        -- an implant: the operations' own function writes it, with its own rules
          select z1.op_id, coalesce(z1.used, 0) u into i from hospital.op_items z1 where z1.id = q.op_item; spent := i.u;
          perform public.hospital_operations_act(p_branch, 'payer', jsonb_build_object('op', i.op_id, 'id', q.op_item, 'ok', k <> 'refused', 'no', p->>'no', 'picture', p->'picture', 'note', left(p->>'reason', 300)));
          select * into q from hospital_claims.approvals where id = q.id;
        end if;
        if k = 'refused' and q.scope = 'item' and spent = 0 then t := hospital.pick(p->>'bearer', array['patient', 'again'], 'اختر: على المريض أو يُعاد الطلب'); if t = 'patient' then ta := hospital_claims.told_at(p); end if; end if;
        update hospital_claims.approvals set state = k, no = nullif(btrim(coalesce(p->>'no', '')), ''), amount = n, days = d, file_id = f, reason = case when k = 'refused' then btrim(p->>'reason') end, bearer = t, told = case when t = 'patient' then p->>'told' end, told_at = ta, replied_by = me, replied_at = now() where id = q.id returning * into q;
        if t = 'patient' and q.line_id is not null and not billed then
          update case_file.lines set bearer = 'patient' where (id = q.line_id or corrects = q.line_id) and bearer <> 'patient'; if found then perform case_file.log(a, me, 'bearer', jsonb_build_object('name', q.item, 'bearer', 'coverage'), jsonb_build_object('name', q.item, 'bearer', 'patient'), 'رفضت الجهة، وأُبلغ ' || case p->>'told' when 'patient' then 'المريض' else 'المرافق' end); end if;
        elsif t = 'again' then
          insert into hospital_claims.approvals(branch_id, account_id, payer_id, scope, item, line_id, op_item, again_of, ask_amount, ask_note, by_id) values (p_branch, a.id, q.payer_id, 'item', q.item, q.line_id, q.op_item, q.id, q.ask_amount, 'إعادة طلب', me);
        end if;
        perform hospital_claims.apply(a.id, me);
      end if;
      perform hospital_claims.log(p_branch, a.id, q.payer_id, me, case when p_action = 'approve' then 'approve' else 'reply' end, jsonb_build_object('scope', q.scope, 'item', nullif(q.item, ''), 'state', q.state, 'no', q.no, 'amount', q.amount, 'days', q.days), q.reason);

    elsif p_action in ('ask', 'extend') then                                 -- a request that waits for the payer
      if p_action = 'extend' then
        select * into x from hospital_claims.approvals where account_id = a.id and scope = 'stay' and cancelled_at is null and state in ('approved', 'partial'); if not found then raise exception 'لا توجد موافقة على الإقامة لتمديدها'; end if;
        if exists (select 1 from hospital_claims.approvals where account_id = a.id and scope = 'extend' and cancelled_at is null and state = 'waiting') then raise exception 'يوجد طلب تمديد ينتظر رد الجهة'; end if;
        k := hospital.pick(p->>'why', array['days', 'operation', 'complication', 'amount'], 'اختر سبب التمديد');
      elsif coalesce(p->>'line', '') <> '' and not exists (select 1 from case_file.lines l where l.id::text = p->>'line' and l.account_id = a.id and l.bearer = 'coverage' and l.state = 'on' and not l.reversed and l.reverses is null and l.corrects is null) then raise exception 'البند غير موجود في الحساب'; end if;
      if coalesce(btrim(p->>'amount'), '') not in ('', '0') then n := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ بالأرقام'), 2); end if; if p_action = 'extend' and coalesce(btrim(p->>'days'), '') not in ('', '0') then if p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if; d := (p->>'days')::int; end if;
      if p_action = 'extend' and n is null and d is null then raise exception 'اكتب المبلغ المطلوب أو الأيام'; end if;
      if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); elsif k in ('operation', 'complication') then raise exception 'أرفق تقرير الطبيب المعالج'; end if;
      insert into hospital_claims.approvals(branch_id, account_id, payer_id, scope, item, line_id, why, ask_no, ask_amount, ask_days, ask_note, ask_file, by_id)
        values (p_branch, a.id, case when p_action = 'extend' then x.payer_id else v.id end, case when p_action = 'extend' then 'extend' else 'item' end, case when p_action = 'extend' then '' when coalesce(p->>'line', '') <> '' then (select l.name from case_file.lines l where l.id::text = p->>'line') else hospital.need(p->>'item', 2, 200, 'اكتب البند') end,
          case when p_action = 'ask' then nullif(p->>'line', '')::bigint end, k, left(btrim(coalesce(p->>'no', '')), 60), n, d, left(btrim(coalesce(p->>'note', '')), 500), f, me) returning * into q;
      perform hospital_claims.log(p_branch, a.id, q.payer_id, me, 'ask', jsonb_build_object('scope', q.scope, 'item', nullif(q.item, ''), 'no', nullif(q.ask_no, ''), 'amount', n, 'days', d));
    elsif p_action = 'cancel' then
      if q.op_item is not null then raise exception 'رد الجهة على الغرسة يُصحَّح من العمليات'; end if; if billed and q.state <> 'waiting' then raise exception 'صدرت الفاتورة على هذه الموافقة، فلا تُلغى'; end if;
      if q.scope = 'stay' and exists (select 1 from hospital_claims.approvals where account_id = a.id and scope = 'extend' and cancelled_at is null and state <> 'refused') then raise exception 'ألغِ التمديد أولًا'; end if;
      update hospital_claims.approvals set cancelled_by = me, cancelled_at = now(), cancel_reason = hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء') where id = q.id; perform hospital_claims.apply(a.id, me);
      perform hospital_claims.log(p_branch, a.id, q.payer_id, me, 'cancel', jsonb_build_object('scope', q.scope, 'item', nullif(q.item, ''), 'no', q.no), p->>'reason');
    else                                                                     -- rule: an implant that was used and refused
      if not (hospital_claims.approval_json(q)->>'rule')::boolean then raise exception 'هذا الصنف لا ينتظر قرارًا'; end if; if billed then raise exception 'صدرت الفاتورة'; end if;
      select z1.*, o.closed_at, o.in_at, 'op:' || o.id || ':item:' || z1.id ref into i from hospital.op_items z1 join hospital.operations o on o.id = z1.op_id where z1.id = q.op_item; if i.closed_at is null then raise exception 'العملية لم تُغلق بعد'; end if;
      k := hospital.pick(p->>'bearer', array['patient', 'hospital'], 'اختر من يتحمله'); t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب القرار'); if k = 'patient' then ta := hospital_claims.told_at(p); end if;
      insert into hospital_claims.rulings(op_item, branch_id, account_id, bearer, told, told_at, reason, by_id) values (q.op_item, p_branch, a.id, k, case when k = 'patient' then p->>'told' end, ta, t, me);
      if k = 'patient' then                                                  -- a line without a price: accounts price it in the case file, and the bill waits for it
        n := case_file.operation_line(y.id, i.ref, i.name, 'supplies', i.used, null, i.in_at, me); update case_file.lines set bearer = 'patient' where id = n and bearer <> 'patient';
      end if;
      insert into hospital_bill.settled(branch_id, account_id, ref, reason, by_id) values (p_branch, a.id, i.ref, case k when 'patient' then 'على المريض: ' else 'تتحمله المستشفى: ' end || left(t, 400), me) on conflict do nothing;
      perform hospital_claims.log(p_branch, a.id, q.payer_id, me, 'rule', jsonb_build_object('item', i.name, 'bearer', k), t);
    end if;
    select * into a from case_file.accounts where id = a.id; if public.patient_branch_ok(p_branch) then one := jsonb_build_object('one', hospital_claims.stay_one(a)); end if;

  -- ── claims ──
  elsif p_action in ('claim_payer', 'paper', 'paper_undo', 'medical', 'accounts', 'head', 'send', 'answer', 'refuse_reply', 'result', 'accept', 'accept_decide', 'money', 'money_undo') then
    select * into c from hospital_claims.claims where id::text = p->>'claim' and branch_id = p_branch for update; if not found then raise exception 'المطالبة غير موجودة'; end if; select * into b from hospital_bill.bills where id = c.bill_id; k := hospital_claims.claim_state(c);
    if p_action = 'claim_payer' then
      if c.payer_id is not null then raise exception 'الجهة مسجلة على المطالبة'; end if; select * into v from hospital_claims.payers where id::text = p->>'payer' and branch_id = p_branch; if not found then raise exception 'اختر الجهة'; end if;
      update hospital_claims.claims set payer_id = v.id where id = c.id; w := jsonb_build_object('name', v.name);
    elsif p_action in ('paper', 'paper_undo') then
      if k not in ('payer', 'papers', 'medical', 'accounts') then raise exception 'راجعت الحسابات المستندات. أعد المطالبة أولًا لتغييرها'; end if;
      if p_action = 'paper' then perform hospital.pick(p->>'kind', array['approval', 'report', 'results', 'operation', 'other'], 'اختر المستند'); insert into hospital_claims.papers(branch_id, claim_id, kind, file_id, by_id) values (p_branch, c.id, p->>'kind', hospital_bill.file_add(p_branch, p->'picture', me), me); w := jsonb_build_object('paper', p->>'kind');
      else update hospital_claims.papers set ended_by = me, ended_at = now() where id::text = p->>'id' and claim_id = c.id and ended_at is null returning kind into t; if not found then raise exception 'المستند غير موجود'; end if; w := jsonb_build_object('paper', t); end if;
    elsif p_action in ('medical', 'accounts', 'head') then
      if k <> p_action then raise exception '%', case k when 'payer' then 'اختر الجهة أولًا' when 'papers' then 'المستندات لم تكتمل' when 'medical' then 'تنتظر المراجعة الطبية' when 'accounts' then 'تنتظر مراجعة الحسابات' when 'head' then 'تنتظر الاعتماد' when 'send' then 'اكتملت المراجعة' else 'أُرسلت المطالبة' end; end if;
      if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر القرار'; end if; if p_action = 'head' and (hospital_claims.review(c, 'accounts')).by_id = me then raise exception 'يعتمد المطالبة شخص آخر غير من راجعها' using errcode = '42501'; end if;
      if not (p->>'ok')::boolean then perform hospital.need(p->>'note', 3, 500, 'اكتب سبب الإعادة'); elsif p_action = 'medical' then perform hospital.need(p->>'diagnosis', 2, 500, 'اكتب التشخيص'); end if;
      if p_action = 'accounts' and (p->>'ok')::boolean and ((hospital_bill.now_sums(b)->>'waiting')::int > 0 or hospital_bill.late(b) <> '[]') then raise exception 'الفاتورة عليها تصحيح لم ينتهِ'; end if;
      insert into hospital_claims.reviews(branch_id, claim_id, step, ok, diagnosis, code, op_code, note, by_id) values (p_branch, c.id, p_action, (p->>'ok')::boolean, case when p_action = 'medical' then left(btrim(coalesce(p->>'diagnosis', '')), 500) else '' end, case when p_action = 'medical' then left(btrim(coalesce(p->>'code', '')), 40) else '' end, case when p_action = 'medical' then left(btrim(coalesce(p->>'op_code', '')), 40) else '' end, left(btrim(coalesce(p->>'note', '')), 500), me);
      if not (p->>'ok')::boolean then w := jsonb_build_object('step', p_action); p_action := 'return'; end if; t := p->>'note';
    elsif p_action = 'send' then
      if k <> 'send' then raise exception 'المطالبة لم تكتمل أو أُرسلت من قبل'; end if; if (hospital_claims.terms_of(c.payer_id)).id is null then raise exception 'تعليمات الجهة غير معتمدة، فلا تُرسل لها مطالبة'; end if;
      s := hospital_bill.now_sums(b); if (s->>'waiting')::int > 0 or hospital_bill.late(b) <> '[]' then raise exception 'الفاتورة عليها تصحيح لم ينتهِ'; end if; if p ? 'amount' and (p->>'amount')::numeric <> (s->>'payer')::numeric then raise exception 'تغيّر نصيب الجهة إلى %. راجعه ثم أرسل', hospital_bill.money((s->>'payer')::numeric); end if;
      update hospital_claims.claims set sent_by = me, sent_at = now(), sent_no = left(btrim(coalesce(p->>'no', '')), 60), amount = (s->>'payer')::numeric where id = c.id returning * into c; w := jsonb_build_object('amount', c.amount, 'no', nullif(c.sent_no, ''));
    elsif p_action = 'answer' then                                           -- what it accepted; the rest by item
      if k <> 'sent' then raise exception '%', case when c.sent_at is null then 'المطالبة لم تُرسل بعد' else 'سُجِّل رد الجهة من قبل' end; end if; n := round(hospital.num(p->>'accepted', 0, 99999999, 'اكتب المبلغ المقبول'), 2); if n > c.amount then raise exception 'المقبول أكبر من المطلوب'; end if;
      tm := hospital_claims.terms_of(c.payer_id); w := coalesce(p->'refused', '[]'); if jsonb_typeof(w) <> 'array' or jsonb_array_length(w) > 100 then raise exception 'بيانات غير كاملة'; end if; m := 0;
      if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); end if;
      update hospital_claims.claims set answered_by = me, answered_at = now(), answer_no = left(btrim(coalesce(p->>'no', '')), 60), answer_file = f where id = c.id returning * into c;
      for s in select * from jsonb_array_elements(w) loop
        select l.* into i from hospital_bill.bill_lines l where l.bill_id = c.bill_id and l.id::text = s->>'line' and l.payer > 0; if not found then raise exception 'اختر البند المرفوض'; end if; z := round(hospital.num(s->>'amount', 0.01, 99999999, 'اكتب المبلغ المرفوض من: ' || i.name), 2); m := m + z;
        insert into hospital_claims.refusals(branch_id, claim_id, bill_line_id, name, amount, why, note, act, by_id, reply_until) values (p_branch, c.id, i.id, i.name, z, hospital.pick(s->>'why', array['paper', 'cover', 'limit', 'other'], 'اختر سبب الرفض: ' || i.name), case when s->>'why' = 'other' then hospital.need(s->>'note', 3, 500, 'اكتب سبب الرفض: ' || i.name) else left(btrim(coalesce(s->>'note', '')), 500) end,
          hospital.pick(s->>'act', array['reply', 'accept'], 'اختر الإجراء: ' || i.name), me, case when s->>'act' = 'reply' then now() + make_interval(hours => tm.reply_hours) end);
      end loop;
      if m <> c.amount - n then raise exception 'مجموع المرفوض % لا يساوي الباقي %', hospital_bill.money(m), hospital_bill.money(c.amount - n); end if; w := jsonb_build_object('amount', n, 'refused', nullif(m, 0));
    elsif p_action in ('refuse_reply', 'result', 'accept', 'accept_decide') then
      select * into r from hospital_claims.refusals where id::text = p->>'id' and claim_id = c.id for update; if not found or r.closed_at is not null then raise exception 'البند المرفوض غير موجود'; end if; w := jsonb_build_object('item', r.name, 'amount', r.amount);
      if p_action = 'refuse_reply' then
        if r.act <> 'reply' or r.replied_at is not null then raise exception 'سُجِّل الرد من قبل'; end if; t := hospital.need(p->>'note', 3, 500, 'اكتب الرد المرسل إلى الجهة'); if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); end if;
        update hospital_claims.refusals set replied_by = me, replied_at = now(), reply_note = t, reply_file = f where id = r.id;
      elsif p_action = 'result' then                                         -- the payer's second word: what is left of it is a new row
        if r.act <> 'reply' or r.replied_at is null then raise exception 'سجّل الرد على الجهة أولًا'; end if; n := round(hospital.num(p->>'accepted', 0, 99999999, 'اكتب المبلغ المقبول'), 2); if n > r.amount then raise exception 'المقبول أكبر من المرفوض'; end if;
        update hospital_claims.refusals set closed_at = now() where id = r.id;
        if n < r.amount then insert into hospital_claims.refusals(branch_id, claim_id, after_id, bill_line_id, name, amount, why, note, act, by_id, reply_until) values (p_branch, c.id, r.id, r.bill_line_id, r.name, r.amount - n, r.why, r.note, hospital.pick(p->>'act', array['reply', 'accept'], 'اختر الإجراء في الباقي'), me, case when p->>'act' = 'reply' then now() + make_interval(hours => (hospital_claims.terms_of(c.payer_id)).reply_hours) end); end if;
        w := w || jsonb_build_object('accepted', n);
      elsif p_action = 'accept' then                                         -- give up answering: it waits for the head
        if r.act <> 'reply' then raise exception 'قبول الرفض ينتظر الاعتماد'; end if; t := hospital.need(p->>'note', 3, 500, 'اكتب سبب قبول الرفض'); update hospital_claims.refusals set closed_at = now() where id = r.id;
        insert into hospital_claims.refusals(branch_id, claim_id, after_id, bill_line_id, name, amount, why, note, act, by_id) values (p_branch, c.id, r.id, r.bill_line_id, r.name, r.amount, r.why, left(concat_ws(' · ', nullif(r.note, ''), t), 500), 'accept', me);
      else
        if r.act <> 'accept' or r.ok is not null then raise exception 'البند لا ينتظر الاعتماد'; end if; if r.by_id = me then raise exception 'يعتمد قبول الرفض شخص آخر غير من طلبه' using errcode = '42501'; end if; if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
        t := case when (p->>'ok')::boolean then left(btrim(coalesce(p->>'note', '')), 500) else hospital.need(p->>'note', 3, 500, 'اكتب السبب') end;
        update hospital_claims.refusals set ok = (p->>'ok')::boolean, decided_by = me, decided_at = now(), decide_note = t, closed_at = case when not (p->>'ok')::boolean then now() end where id = r.id;
        if not (p->>'ok')::boolean then insert into hospital_claims.refusals(branch_id, claim_id, after_id, bill_line_id, name, amount, why, note, act, by_id, reply_until) values (p_branch, c.id, r.id, r.bill_line_id, r.name, r.amount, r.why, r.note, 'reply', r.by_id, now() + make_interval(hours => (hospital_claims.terms_of(c.payer_id)).reply_hours)); end if;
        p_action := case when (p->>'ok')::boolean then 'accept_ok' else 'accept_no' end;
      end if;
    elsif p_action = 'money' then                                            -- a record only, nothing is posted anywhere
      if c.answered_at is null then raise exception 'لم يُسجَّل رد الجهة بعد'; end if; s := hospital_claims.claim_sums(c); n := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المحصّل'), 2); if n > (s->>'accepted')::numeric - (s->>'got')::numeric then raise exception 'المبلغ أكبر من المقبول الذي لم يُحصَّل'; end if;
      t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال أو التحويل'); if exists (select 1 from hospital_claims.money where branch_id = p_branch and receipt_no = t and cancelled_at is null) then raise exception 'الرقم مسجل من قبل'; end if;
      insert into hospital_claims.money(branch_id, claim_id, amount, method, receipt_no, by_id) values (p_branch, c.id, n, hospital.pick(p->>'method', array['cash', 'transfer', 'cheque'], 'اختر طريقة السداد'), t, me); w := jsonb_build_object('amount', n, 'receipt', t); t := null;
    else
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء'); update hospital_claims.money set cancelled_by = me, cancelled_at = now(), cancel_reason = t where id::text = p->>'id' and claim_id = c.id and cancelled_at is null returning amount into n; if not found then raise exception 'التحصيل غير موجود'; end if; w := jsonb_build_object('amount', n);
    end if;
    perform hospital_claims.log(p_branch, c.account_id, c.payer_id, me, p_action, coalesce(w, '{}'), t);
    -- the one sum that must always hold: accepted + refused + given up = what was asked for; and no more was collected than accepted
    select * into c from hospital_claims.claims where id = c.id; s := hospital_claims.claim_sums(c); if c.answered_at is not null and ((s->>'accepted')::numeric < 0 or (s->>'got')::numeric > (s->>'accepted')::numeric) then raise exception 'مجموع المطالبة غير متوازن'; end if;
    if public.patient_branch_ok(p_branch) then one := jsonb_build_object('one', hospital_claims.one(p_branch, 'claim', c.id)); end if;
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital_claims.board(p_branch) || one;
end $$;

-- ───────────────────────── the setup: who does what ─────────────────────────
create function hospital_claims.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital_claims.head(p_branch) || jsonb_build_object(
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', case d.code when 'theatre_approvals' then 'مكتب الموافقات الطبية' else d.name end, 'here', d.code in ('theatre_approvals', 'claim_reviewer'), 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by array_position(hospital_claims.duty_codes(), d.code)) from hospital.duties d where d.code = any(hospital_claims.duty_codes())),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch)))) $$;
create function public.hospital_claims_setup(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin if public.my_admin_id() is not null and not public.has_role('super_admin') then raise exception 'الإعداد للسوبر أدمن فقط' using errcode = '42501'; end if; perform hospital_claims.access(p_branch); return hospital_claims.setup_board(p_branch); end $$;
create function public.hospital_claims_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; t text; a hospital.assignments; here constant text[] := array['theatre_approvals', 'claim_reviewer'];
begin
  if public.my_admin_id() is not null and not public.has_role('super_admin') then raise exception 'الإعداد للسوبر أدمن فقط' using errcode = '42501'; end if; me := hospital_claims.access(p_branch);
  if p_action = 'assign' then
    perform hospital.pick(p->>'duty', here, 'اختر المهمة'); select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch)); if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me); perform hospital_claims.log(p_branch, null, null, me, 'assign', jsonb_build_object('duty', p->>'duty', 'person', t));
  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty = any(here) and ended_at is null returning * into a; if not found then raise exception 'المهمة انتهت من قبل'; end if; perform hospital_claims.log(p_branch, null, null, me, 'unassign', jsonb_build_object('duty', a.duty, 'person', hospital.who(a.admin_id)));
  else raise exception 'إجراء غير معروف'; end if;
  return hospital_claims.setup_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital_claims from public, anon, authenticated;
-- grant-decision: hospital_claims.keep
-- grant-decision: hospital_claims.log
-- grant-decision: hospital_claims.is_on
-- grant-decision: hospital_claims.duty_codes
-- grant-decision: hospital_claims.access
-- grant-decision: hospital_claims.head
-- grant-decision: hospital_claims.terms_json
-- grant-decision: hospital_claims.terms_of
-- grant-decision: hospital_claims.payers_json
-- grant-decision: hospital_claims.allowed
-- grant-decision: hospital_claims.limit_guard
-- grant-decision: hospital_claims.apply
-- grant-decision: hospital_claims.pull
-- grant-decision: hospital_claims.approval_json
-- grant-decision: hospital_claims.stay_row
-- grant-decision: hospital_claims.open_claims
-- grant-decision: hospital_claims.papers_json
-- grant-decision: hospital_claims.review
-- grant-decision: hospital_claims.claim_sums
-- grant-decision: hospital_claims.refusal_json
-- grant-decision: hospital_claims.claim_state
-- grant-decision: hospital_claims.claim_row
-- grant-decision: hospital_claims.board
-- grant-decision: hospital_claims.log_json
-- grant-decision: hospital_claims.stay_one
-- grant-decision: hospital_claims.claim_one
-- grant-decision: hospital_claims.one
-- grant-decision: hospital_claims.told_at
-- grant-decision: hospital_claims.setup_board
revoke all on function public.hospital_claims_home(), public.hospital_claims(uuid), public.hospital_claims_one(uuid, text, uuid), public.hospital_claims_file(uuid, uuid), public.hospital_claims_act(uuid, text, jsonb), public.hospital_claims_setup(uuid), public.hospital_claims_setup_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_claims_home(), public.hospital_claims(uuid), public.hospital_claims_one(uuid, text, uuid), public.hospital_claims_file(uuid, uuid), public.hospital_claims_act(uuid, text, jsonb), public.hospital_claims_setup(uuid), public.hospital_claims_setup_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.hospital_claims_home
-- grant-decision: public.hospital_claims
-- grant-decision: public.hospital_claims_one
-- grant-decision: public.hospital_claims_file
-- grant-decision: public.hospital_claims_act
-- grant-decision: public.hospital_claims_setup
-- grant-decision: public.hospital_claims_setup_act

-- the first hospital: its row, switched OFF
insert into hospital_claims.branches(branch_id, claims_on) values ('b0000000-0000-4000-8000-000000000002', false);

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the module changed but its one trigger', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_claims%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_claims' and t.tgname <> 'hospital_claims_limit'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right, a branch', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull)
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital_claims'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and((has_function_privilege('authenticated', p.oid, 'execute') = (n.nspname = 'public')) and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital_claims' or p.proname like 'hospital\_claims%';
insert into dry(step, ok, actual) select 'every branch is switched off', not bool_or(claims_on), count(*)::text from hospital_claims.branches;
insert into dry(step, ok, actual) select 'the new duty is given to nobody', count(*) = 0, count(*)::text from hospital.assignments a join hospital.duties d on d.code = a.duty where 'hospital_claims' = any(d.services);
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 11);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hc-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hc-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 11 on conflict do nothing;   -- 11 stays a clinic account
-- the caller and the other settings of this trial, kept to this transaction
create function pg_temp.me(p int) returns void language plpgsql as $$ declare v uuid := (select u from tp where n = p); begin
  execute format('set local "request.jwt.claim.sub" = %L', coalesce(v::text, '')); execute format('set local "request.jwt.claims" = %L', case when v is null then '' else jsonb_build_object('sub', v, 'role', 'authenticated')::text end); set local "ssmpd.ro" = ''; end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default 'P0001') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002'; r jsonb; d jsonb; o jsonb; m text := ''; i int; p uuid; bed int; s uuid; acc uuid; c1 int; l bigint; l2 bigint; pay uuid; pr uuid; no text; cl uuid; py int; a numeric; pic jsonb; b0 bigint; rid bigint; rx bigint; q0 jsonb;
begin
  for i in 1..11 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.hospital_claims(%L)', z), '42501') || (select case when public.hospital_claims_home() = '[]' then '' else 'home' end); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone, and nothing to show', m = '', m);
  -- an invented patient with a payer on an invented bed for 20 hours. Nobody is signed in while he is added: a trigger gives a patient the branch of the person who adds him
  perform pg_temp.me(null);
  insert into public.patients(full_name, phone, age, branch_id) values ('مريض تجربة المطالبة', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, z) returning id into p;
  insert into inpatient.beds(branch_id, unit_id, name, sort) select z, id, 'سرير تجربة المطالبة', 999 from inpatient.units where branch_id = z and code = 'emergency' returning id into bed;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (z, p, 'stay', now() - interval '20 hours', now() + interval '1 day', 'د. تجربة', 'direct', 'insurance', true, true, (select x.a from tp x where n = 1)) returning id into s;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, s, bed, now() - interval '20 hours', (select x.a from tp x where n = 1));
  insert into case_file.classes(branch_id, name) values (z, 'درجة تجربة المطالبة') returning id into c1;
  insert into case_file.prices(branch_id, class_id, kind, price, by_id, at) values (z, c1, 'stay', 200, (select x.a from tp x where n = 1), now() - interval '60 hours');
  insert into case_file.placed(branch_id, bed_id, class_id, by_id) values (z, bed, c1, (select x.a from tp x where n = 1));
  update case_file.branches set case_on = true where branch_id = z; update hospital_bill.branches set bill_on = true, service_bearer = 'patient', stamp_bearer = 'patient' where branch_id = z; update hospital_claims.branches set claims_on = true where branch_id = z; update hospital.branches set support_on = true where branch_id = z;
  insert into hospital.branch_services(branch_id, service, is_on, on_at, changed_by) values (z, 'security', true, now(), (select x.a from tp x where n = 1)) on conflict (branch_id, service) do update set is_on = true;
  perform pg_temp.duty(1, 'patient_accounts'), pg_temp.duty(2, 'patient_accounts'), pg_temp.duty(2, 'patient_accounts_head'), pg_temp.duty(3, 'hospital_cash'), pg_temp.duty(4, 'leave_doctor'), pg_temp.duty(5, 'leave_nursing'), pg_temp.duty(6, 'leave_pharmacy'), pg_temp.duty(7, 'leave_stores'), pg_temp.duty(8, 'guard'), pg_temp.duty(9, 'theatre_approvals'), pg_temp.duty(10, 'claim_reviewer');
  pic := jsonb_build_object('mime', 'image/jpeg', 'b64', translate(encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64'), E'\n', ''));
  b0 := (select coalesce(sum(n_tup_ins + n_tup_upd + n_tup_del), 0) from pg_stat_xact_all_tables where schemaname in ('clinic_finance', 'clinic_reception', 'accounting'));
  -- the payer's instructions: written by one, approved by another
  perform pg_temp.me(1); r := public.hospital_claims_act(z, 'payer_add', '{"name":"جهة تجربة المطالبة"}'); py := (select id from hospital_claims.payers where branch_id = z and name = 'جهة تجربة المطالبة');
  perform public.hospital_claims_act(z, 'terms', jsonb_build_object('payer', py, 'needs', '["admission"]'::jsonb, 'alert_percent', '80', 'send_days', '7', 'reply_hours', '48', 'pay_days', ''));
  rid := (select id from hospital_claims.terms where payer_id = py); perform pg_temp.me(2); perform public.hospital_claims_act(z, 'terms_decide', jsonb_build_object('id', rid, 'ok', true));
  insert into dry(step, ok, actual) values ('the instructions of a payer are in force after a second person', (select ok from hospital_claims.terms where id = rid), null);
  -- the letter of the payer is the limit of the account
  perform pg_temp.me(9); r := public.hospital_claims_act(z, 'approve', jsonb_build_object('stay', s, 'payer', py, 'scope', 'stay', 'no', 'تجربة', 'amount', '300', 'days', '', 'share', '10', 'class_id', c1, 'picture', pic))->'one'; acc := (select id from case_file.accounts where stay_id = s);
  insert into dry(step, ok, actual) select 'the approval is the limit of the account, with the share', limit_amount = 300 and payer_share = 90, limit_amount::text from case_file.accounts where id = acc;
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'no other limit is typed beside it', q = '', q from pg_temp.refused(format('select public.case_file_act(%L, ''terms'', %L)', z, jsonb_build_object('account', acc, 'share', '90', 'amount', '9000', 'days', '', 'reason', 'تجربة'))) q;
  perform public.case_file_act(z, 'manual', jsonb_build_object('account', acc, 'name', 'خدمة تجربة', 'grp', 'medical', 'qty', '1', 'price', '300', 'bearer', 'coverage', 'reason', 'تجربة')); l := (select id from case_file.lines where account_id = acc and source = 'manual' and state = 'waiting'); perform pg_temp.me(2); perform public.case_file_act(z, 'decide', jsonb_build_object('account', acc, 'line', l, 'ok', true));
  perform public.case_file_act(z, 'manual', jsonb_build_object('account', acc, 'name', 'صنف تجربة', 'grp', 'medical', 'qty', '1', 'price', '40', 'bearer', 'coverage', 'reason', 'تجربة')); l2 := (select id from case_file.lines where account_id = acc and source = 'manual' and state = 'waiting'); perform pg_temp.me(1); perform public.case_file_act(z, 'decide', jsonb_build_object('account', acc, 'line', l2, 'ok', true));
  perform pg_temp.me(9); r := public.hospital_claims_act(z, 'extend', jsonb_build_object('stay', s, 'why', 'amount', 'amount', '700', 'days', '0'))->'one'; insert into dry(step, ok, actual) values ('the used part passed the alert, and an extension waits', (r->>'alert')::boolean and jsonb_array_length(r->'waiting') = 1 and (r->>'limit')::numeric = 300, r->>'percent');
  r := public.hospital_claims_act(z, 'reply', jsonb_build_object('stay', s, 'id', r #>> '{waiting,0,id}', 'answer', 'approved', 'no', 'تجربة', 'amount', '700', 'picture', pic))->'one'; insert into dry(step, ok, actual) values ('its answer raises the limit', (r->>'limit')::numeric = 1000, r->>'limit');
  -- a refused item: nothing moves to the patient before he was told
  r := public.hospital_claims_act(z, 'ask', jsonb_build_object('stay', s, 'payer', py, 'line', l2))->'one'; q0 := jsonb_build_object('stay', s, 'id', r #>> '{waiting,0,id}', 'answer', 'refused', 'reason', 'غير مشمول', 'bearer', 'patient');
  insert into dry(step, ok, actual) select 'a refused item does not move before the patient was told', q = '' and (select bearer from case_file.lines where id = l2) = 'coverage', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''reply'', %L)', z, q0)) q;
  perform public.hospital_claims_act(z, 'reply', q0 || jsonb_build_object('told', 'patient', 'told_at', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'))); insert into dry(step, ok, actual) select 'told: now it is his', bearer = 'patient', bearer from case_file.lines where id = l2;
  insert into dry(step, ok, actual) select 'an answer does not change', q = '', q from pg_temp.refused(format('update hospital_claims.approvals set amount = 1 where account_id = %L', acc)) q;
  -- the way out, by the bill's own functions
  perform pg_temp.me(4); perform public.hospital_bill_act(z, 'order', jsonb_build_object('stay', s, 'reason', 'improved', 'doctor', 'د. تجربة', 'report', true));
  perform pg_temp.me(7); perform public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'stores', 'none', true)); perform pg_temp.me(6); perform public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'pharmacy', 'none', true)); perform pg_temp.me(5); perform public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'nursing', 'none', true));
  perform pg_temp.me(1); d := public.hospital_bill_one(z, s)->'draft'; r := public.hospital_bill_act(z, 'issue', jsonb_build_object('stay', s, 'total', d->'total'))->'one'; pay := (select id from case_file.payments where account_id = acc and state = 'waiting'); a := (r #>> '{bill,payer}')::numeric;
  insert into dry(step, ok, actual) values ('the bill reads the approved limit', r #>> '{bill,no}' is not null and a = 270 + 180 * (select count(*) from case_file.lines where account_id = acc and source = 'day' and not reversed and reverses is null), a::text);
  insert into dry(step, ok, actual) select 'no claim while he is inside', count(*) = 0, count(*)::text from jsonb_array_elements(public.hospital_claims(z)->'claims');
  perform pg_temp.me(3); perform public.hospital_bill_act(z, 'collect', jsonb_build_object('stay', s, 'payment', pay, 'received', (select amount::text from case_file.payments where id = pay), 'method', 'cash', 'receipt', 'تجربة ' || left(pay::text, 8), 'safe', 'main'));
  perform pg_temp.me(1); r := public.hospital_bill_act(z, 'permit', jsonb_build_object('stay', s, 'items', '{"report":"given","prescription":"given","advice":"given","danger":"given","results":"none","valuables":"none"}'::jsonb, 'taker', 'patient', 'sig', 'M10 60L40 20L70 80L100 40L130 70'))->'one'; no := r #>> '{permit,no}'; pr := (select id from hospital.patient_permits where stay_id = s and state = 'issued');
  perform pg_temp.me(8); perform public.hospital_security_act(z, 'exit_check', jsonb_build_object('permit_id', pr, 'no', no, 'match', true));
  -- the claim
  perform pg_temp.me(1); r := public.hospital_claims(z); cl := (select id from hospital_claims.claims where account_id = acc); r := public.hospital_claims_one(z, 'claim', cl); insert into dry(step, ok, actual) values ('he left: one claim, for the payer''s part of the bill', r->>'state' = 'papers' and (r #>> '{sums,asked}')::numeric = a, r->>'no');
  r := public.hospital_claims_act(z, 'paper', jsonb_build_object('claim', cl, 'kind', 'report', 'picture', pic))->'one'; insert into dry(step, ok, actual) select 'accounts do not pass before the medical review', q = '', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''accounts'', %L)', z, jsonb_build_object('claim', cl, 'ok', true))) q;
  perform pg_temp.me(10); o := public.hospital_claims_act(z, 'medical', jsonb_build_object('claim', cl, 'ok', true, 'diagnosis', 'تشخيص تجربة'))->'one'; insert into dry(step, ok, actual) values ('the medical reviewer sees no amount', not o ? 'sums' and not o ? 'total' and not o ? 'lines', null);
  perform pg_temp.me(2); perform public.hospital_claims_act(z, 'accounts', jsonb_build_object('claim', cl, 'ok', true)); insert into dry(step, ok, actual) select 'who reviewed it does not approve it', q = '', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''head'', %L)', z, jsonb_build_object('claim', cl, 'ok', true)), '42501') q;
  perform pg_temp.duty(1, 'patient_accounts_head'); perform pg_temp.me(1); perform public.hospital_claims_act(z, 'head', jsonb_build_object('claim', cl, 'ok', true)); r := public.hospital_claims_act(z, 'send', jsonb_build_object('claim', cl, 'amount', a))->'one';
  insert into dry(step, ok, actual) select 'the refused part must be named in full', q = '', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''answer'', %L)', z, jsonb_build_object('claim', cl, 'accepted', (a - 50)::text, 'refused', '[]'::jsonb))) q;
  r := public.hospital_claims_act(z, 'answer', jsonb_build_object('claim', cl, 'accepted', (a - 50)::text, 'refused', jsonb_build_array(jsonb_build_object('line', r #>> '{lines,0,id}', 'amount', '50', 'why', 'cover', 'act', 'accept'))))->'one'; rx := (r #>> '{refusals,0,id}')::bigint;
  insert into dry(step, ok, actual) select 'who asked to accept a refusal does not approve it', q = '', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''accept_decide'', %L)', z, jsonb_build_object('claim', cl, 'id', rx, 'ok', true)), '42501') q;
  perform pg_temp.me(2); r := public.hospital_claims_act(z, 'accept_decide', jsonb_build_object('claim', cl, 'id', rx, 'ok', true))->'one'; insert into dry(step, ok, actual) values ('accepted + refused + given up = asked', (r #>> '{sums,accepted}')::numeric = a - 50 and (r #>> '{sums,lost}')::numeric = 50 and (r #>> '{sums,refused}')::numeric = 0, r->>'sums');
  perform pg_temp.me(3); insert into dry(step, ok, actual) select 'no more is collected than was accepted', q = '', q from pg_temp.refused(format('select public.hospital_claims_act(%L, ''money'', %L)', z, jsonb_build_object('claim', cl, 'amount', a::text, 'method', 'transfer', 'receipt', 'تجربة'))) q;
  r := public.hospital_claims_act(z, 'money', jsonb_build_object('claim', cl, 'amount', (a - 50)::text, 'method', 'transfer', 'receipt', 'تجربة ' || left(cl::text, 8)))->'one'; insert into dry(step, ok, actual) values ('collected, and the cash sees no paper of the patient', r->>'state' = 'done' and not r ? 'papers' and not r ? 'medical', r->>'state');
  insert into dry(step, ok, actual) select 'no row of the clinics'' money was written', v = b0, (v - b0)::text from (select coalesce(sum(n_tup_ins + n_tup_upd + n_tup_del), 0) v from pg_stat_xact_all_tables where schemaname in ('clinic_finance', 'clinic_reception', 'accounting')) q;
  perform pg_temp.me(11); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.hospital_claims(%L)', z), '42501') q;
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'the clinics have nothing', q = '', q from pg_temp.refused(format('select public.hospital_claims(%L)', sw), '42501') q;
  insert into dry(step, ok, actual) select 'the setup is the super admin''s only', q = '', q from pg_temp.refused(format('select public.hospital_claims_setup(%L)', z), '42501') q;
  perform pg_temp.me(null);
end $$;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital_claims.claims c join hospital_bill.bills b on b.id = c.bill_id where not b.is_test) or exists (select 1 from hospital_claims.approvals q join case_file.accounts a on a.id = q.account_id where not a.is_test) then raise exception 'فيه موافقات أو مطالبات حقيقية: احفظها الأول'; end if;
end $$;
drop trigger hospital_claims_limit on case_file.accounts;
drop function public.hospital_claims_home(), public.hospital_claims(uuid), public.hospital_claims_one(uuid, text, uuid), public.hospital_claims_file(uuid, uuid), public.hospital_claims_act(uuid, text, jsonb), public.hospital_claims_setup(uuid), public.hospital_claims_setup_act(uuid, text, jsonb);
drop schema hospital_claims cascade;
delete from hospital.assignments where duty = 'claim_reviewer';
delete from hospital.duties where code = 'claim_reviewer';
delete from hospital.numbers where kind = 'claim';
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_claims%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_claims') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_claims' and t.tgname <> 'hospital_claims_limit'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
