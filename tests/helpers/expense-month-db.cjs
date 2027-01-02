// «عن شهر» / «يتخصم من إيراد شهر» on PGlite: the «إهلاك الشهر» fixture (the server's business command, post, branch stamp) plus the server's own bodies of the
// expense request, its review and the income report (expense-month-live-defs.json). Invented data only.
const fs = require('fs'), path = require('path'), { boot, U, SONO, ZM, SA, FM, ACC, REC } = require('../fixtures/month-depreciation.cjs'), root = path.resolve(__dirname, '../..');
const DEFS = require('./expense-month-live-defs.json'), R = f => fs.readFileSync(path.join(root, f), 'utf8');
const MIG = R('supabase/migrations/20270101500000_expense_month.sql'), RB = R('supabase/rollbacks/20270101500000_expense_month.rollback.sql');
const EXTRA = `
  alter table clinic_finance.accounts add column kind text; update clinic_finance.accounts set kind = case when code like '5%' then 'expense' else 'asset' end;
  insert into clinic_finance.accounts(code, name, kind) select * from (values ('1112','البنك','asset'),('4110','إيراد','income'),('5225','الإيجار','expense'),('5219','الكهرباء','expense'),('5220','المياه','expense'),('5222','الغاز','expense'),('5223','النفايات','expense'),
    ('5224','أخرى','expense'),('5211','أجور','expense'),('2131','مرتبات مستحقة','liability'),('2142','ضرائب أجور','liability'),('2143','تأمينات','liability'),('1142','سلف','asset')) v(c, n, k) where not exists (select 1 from clinic_finance.accounts a where a.code = v.c);
  create table clinic_finance.account_config(code text primary key references clinic_finance.accounts(code), parent_code text, is_system boolean not null default false, active boolean not null default true, archived boolean not null default false, is_postable boolean not null default true);
  alter table clinic_finance.requests add column kind text, add column shift_id uuid, add column payment_id uuid, add column invoice_id uuid, add column amount numeric(14,2), add column reason text, add column evidence text, add column payload jsonb,
    add column created_by uuid, add column token uuid, add column created_at timestamptz not null default now(), add column status text not null default 'pending', add column reviewed_by uuid, add column reviewed_at timestamptz, add column review_note text;
  alter table clinic_finance.requests alter column id set default gen_random_uuid();
  do $$ begin if not exists (select 1 from pg_constraint where conrelid = 'clinic_finance.requests'::regclass and contype = 'p') then alter table clinic_finance.requests add primary key (id); end if; end $$;
  create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.requests for each row execute function clinic_finance.stamp_branch();
  create unique index if not exists em_payroll_month on clinic_finance.business_requests(subject, (payload->>'month')) where kind = 'payroll' and status in ('pending', 'approved');
  create table if not exists clinic_finance.bill_items(invoice_id uuid); create function clinic_finance.intermediate_own_shift(uuid) returns boolean language sql as 'select false';
  create schema if not exists clinic_reception; create table if not exists clinic_reception.journal(id uuid primary key, workspace_id uuid, finance_entry_id uuid); create table if not exists clinic_reception.workspaces(id uuid primary key, branch_id uuid, mode text);
  -- the day of work is set by the test, so that «approved in January» can be played on any date
  create table public.em_day(d date); insert into public.em_day values ('2027-01-05');
  create or replace function clinic_reception.business_day(timestamptz) returns date language sql stable security definer as $$ select d from public.em_day $$;
  create function clinic_finance.stamp_business_date() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$ begin new.business_date := clinic_reception.business_day(now()); return new; end $$;
  create trigger ab_stamp_business_date before insert on clinic_finance.entries for each row execute function clinic_finance.stamp_business_date();
  create function public.report_allowed(text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select clinic_finance.allowed('review') $$;
  create function public.report_require(text) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$ begin if not public.report_allowed($1) then raise exception 'ليس لديك صلاحية لهذا التقرير'; end if; end $$;
  create function public.report_gl_health(uuid) returns jsonb language sql stable as $$ select '{}'::jsonb $$;
  create table public.em_calc(subject text, contract_id uuid);
  create function public.hr_payroll_calculate(p_person uuid, p_month date) returns jsonb language sql stable security definer as $$ select jsonb_build_object('subject', subject, 'contract_id', contract_id, 'month', p_month, 'allowance', 0, 'salary_deduction', 0) from public.em_calc $$;
  ${Object.values(DEFS).join(';\n')};
  create function public.clinic_finance_review_request(p_id uuid, p_approve boolean, p_note text) returns uuid language sql security definer set search_path = pg_catalog, public as $$ select clinic_finance.review_request_base(p_id, p_approve, p_note) $$;`;
async function makeMonths({ mig = true } = {}) {
  const f = await boot(), { db, as, one, tok } = f; await db.exec(EXTRA); if (mig) await db.exec(MIG);
  let n = 0;
  const day = d => db.query('update public.em_day set d = $1', [d]);
  const ask = async (p = {}, who = ACC) => (await as(who, 'select public.clinic_finance_request($1::jsonb, $2::uuid) v', [JSON.stringify({ kind: 'general_expense', category: 'rent', method: 'bank', amount: 30000, reason: 'إيجار المركز', evidence: 'R-' + ++n, ...p }), tok()]))[0].v;
  const old = async (id, who = FM) => as(who, 'select public.clinic_finance_review_request($1, true, $2)', [id, 'مستند سليم']);
  const charge = async (who, action, p) => (await as(who, 'select public.clinic_finance_charge_month($1, $2::jsonb) v', [action, JSON.stringify(p)]))[0].v;
  const review = (id, p = {}, who = FM) => charge(who, 'review', { id, approve: true, note: 'مستند سليم', ...p });
  const last = m => new Date(Date.UTC(+m.slice(0, 4), +m.slice(5, 7), 0)).toISOString().slice(0, 10);
  const pnl = async (m, who = FM) => (await as(who, 'select public.report_branch_pnl($1::date, $2::date, null) v', [m + '-01', last(m)]))[0].v.totals;
  const net = async m => +(await pnl(m)).net;
  const income = async (d, a) => { const e = tok(); await db.query(`insert into clinic_finance.entries(id, source, source_id, description, created_by, branch_id) values ($1, 'lab_income', $1, 'إيراد تجربة', $2, $3)`, [e, SA, SONO]);
    await db.query('update clinic_finance.entries set business_date = $2 where id = $1', [e, d]); await db.query(`insert into clinic_finance.lines(entry_id, account, debit, credit) values ($1, '1112', $2, 0), ($1, '4110', 0, $2)`, [e, a]); };
  const lines = async id => (await db.query(`select e.source, e.business_date::text d, l.account, l.debit::float8 dr, l.credit::float8 cr from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
     where e.source_id = $1 or e.source_id in (select id from clinic_finance.expense_months where request_id = $1) order by e.business_date, e.source, l.debit desc`, [id])).rows.map(r => [r.source, r.d, r.account, r.dr - r.cr]);
  return { ...f, day, ask, old, charge, review, net, pnl, income, lines };
}
module.exports = { makeMonths, MIG, RB, U, SONO, ZM, SA, FM, ACC, REC };
