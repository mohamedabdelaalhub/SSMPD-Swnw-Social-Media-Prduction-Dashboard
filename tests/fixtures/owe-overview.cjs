// The claims half of «اللي علينا واللي لينا» (20270103304000) on top of tests/fixtures/supplier-page.cjs: stand-in tables shaped like the live ones, the REAL claim_due and the REAL
// reads of «فواتير ومطالبات الجهات» (entity_claims_workspace, entity_claim_document), and invented entities at ages counted from today.
const { U, read, at, day } = require('./supplier-page.cjs');
const cut = (s, a, b) => { const i = s.indexOf(a); if (i < 0) throw Error(a); return s.slice(i, s.indexOf(b, i) + b.length) + '\n'; }, ENT = read('supabase/migrations/20261029003626_entity_service_claims.sql'), PLAT = read('supabase/migrations/20261126180000_platform_audit.sql');
const CLAIMS = `create table public.contracting_entities(id uuid primary key,name text,category text); create table public.contracting_entity_contracts(id uuid primary key,entity_id uuid,contract_number text,status text,booking_billing_kind text,created_at timestamptz default now());
  create table clinic_finance.invoices(id uuid primary key,reference text,voided boolean not null default false,branch_id uuid,created_at timestamptz default now());
  create table clinic_finance.insurance_claims(id uuid primary key default gen_random_uuid(),invoice_id uuid not null,reference text,insurer text,amount numeric(14,2),created_by uuid,created_at timestamptz default now(),contract_id uuid,status text not null default 'submitted');
  create table clinic_finance.insurance_actions(id uuid primary key default gen_random_uuid(),claim_id uuid,kind text,amount numeric(14,2),reference text,reason text,created_by uuid,created_at timestamptz default now(),status text default 'pending',reviewed_at timestamptz,released_allowance numeric default 0,review_note text);
  create table clinic_finance.insurance_claim_receipts(id uuid primary key default gen_random_uuid(),claim_id uuid,amount numeric(14,2),method text,reference text,created_at timestamptz default now(),released_allowance numeric default 0);
  create table clinic_finance.claim_followups(id uuid primary key default gen_random_uuid(),claim_id uuid,due_date date,batch text,note text,next_date date,created_by uuid,created_at timestamptz default now());
  create table clinic_finance.entity_billing_terms(contract_id uuid primary key,settlement_days int);
  create table clinic_finance.entity_service_invoices(invoice_id uuid primary key,entity_id uuid,service_date date,snapshot jsonb,created_by uuid);
  create table clinic_finance.entity_claim_batches(id uuid primary key,entity_id uuid,reference text,period_from date,period_to date,status text,revision int default 1,note text default '',attachments jsonb default '[]',created_by uuid,submitted_at timestamptz,due_date date,created_at timestamptz default now());
  create table clinic_finance.entity_claim_batch_lines(id uuid primary key default gen_random_uuid(),batch_id uuid,claim_id uuid,invoice_id uuid,snapshot jsonb,released boolean not null default false);
  create table clinic_reception.entities(id uuid primary key,workspace_id uuid,name text,contracting_entity_id uuid); create table clinic_reception.invoices(id uuid primary key,workspace_id uuid,created_at timestamptz default now());
  create table clinic_reception.claims(id uuid primary key default gen_random_uuid(),workspace_id uuid,invoice_id uuid,entity_id uuid,amount numeric(14,2),paid numeric(14,2) default 0,contractual numeric(14,2) default 0,status text default 'ready',snapshot jsonb default '{}');
  alter table clinic_reception.workspaces add column branch_id uuid;
  create table clinic_finance.month_end_parties(key text primary key,name text,percent numeric,sort int); create table clinic_finance.month_end_settlements(party text,amount numeric,status text); create table clinic_finance.platform_audits(party text,ours numeric,agreed numeric,status text,to_month date);
  create table if not exists public.admin_active_branch(admin_id uuid primary key,branch_id uuid); create table if not exists public.inventory_branches(id uuid primary key,name text); insert into public.inventory_branches values('${U(90)}','الفرع الرئيسي تجربة'),('${U(91)}','فرع آخر تجربة') on conflict do nothing; create or replace function public.default_branch_id() returns uuid language sql immutable as $$select '${U(90)}'::uuid$$;
  create function public.can_manage_contracting_entities() returns boolean language sql as $$select false$$;
  create function clinic_finance.visible_branches() returns uuid[] language sql stable as $$select case when nullif(current_setting('t.branch',true),'') is null then null else array[current_setting('t.branch',true)::uuid] end$$;
  create function clinic_finance.in_branches(p uuid,v uuid[]) returns boolean language sql stable as $$select v is null or coalesce(p,'${U(90)}'::uuid)=any(v)$$;
  create function public.entity_claim_name_mode(p_entity uuid) returns jsonb language sql as $$select '{"mode":"both"}'::jsonb$$; create function public.insurance_open_shifts() returns jsonb language sql as $$select '[]'::jsonb$$;
  ${cut(ENT, 'create or replace function clinic_finance.claim_due', '\n$$;')}${cut(ENT, 'create or replace function public.entity_claims_workspace', '\nend $$;')}${cut(ENT, 'create or replace function public.entity_claim_document', '\nend $$;')}${cut(PLAT, 'create function clinic_finance.platform_balances', '\n$$;')}`;
let n = 5000; const id = () => U(++n), q = v => v == null ? 'null' : `'${String(v).replace(/'/g, "''")}'`;
const E = { waha: U(801), naqaba: U(802), riyada: U(803), nakheel: U(804) };
// a claim: o = { entity, insurer, day (days ago), by, contract, branch, voided, cancelled, batch, collected, cut }
function claim(amount, o) {
  const inv = id(), cid = id(), ref = 'INV-' + n;
  return { id: cid, inv, sql: `insert into clinic_finance.invoices(id,reference,voided,branch_id,created_at) values('${inv}','${ref}',${!!o.voided},${q(o.branch)},${at(o.day)});insert into clinic_finance.insurance_claims(id,invoice_id,reference,insurer,amount,created_by,created_at,contract_id,status) values('${cid}','${inv}','${ref}',${q(o.insurer || 'جهة')},${amount},'${o.by || U(2)}',${at(o.day)},${q(o.contract)},'${o.cancelled ? 'cancelled' : 'submitted'}');` +
    (o.entity ? `insert into clinic_finance.entity_service_invoices values('${inv}','${o.entity}',${day(o.day)},jsonb_build_object('patient_name','مريض تجربة','service_name','خدمة تجربة','reference','${ref}','total',${amount},'patient_total',0,'entity_total',${amount},'service_date',${day(o.day)},'lines','[]'::jsonb),'${o.by || U(2)}');` : '') +
    (o.batch ? `insert into clinic_finance.entity_claim_batch_lines(batch_id,claim_id,invoice_id,snapshot) values('${o.batch}','${cid}','${inv}',jsonb_build_object('claim_id','${cid}','claimed_amount',${amount},'reference','${ref}','patient_name','مريض تجربة','service_name','خدمة تجربة','invoice_id','${inv}'));` : '') +
    (o.collected ? `insert into clinic_finance.insurance_claim_receipts(claim_id,amount,method,reference,created_at) values('${cid}',${o.collected},'bank','TR-1',${at(19)});` : '') +
    (o.cut ? `insert into clinic_finance.insurance_actions(claim_id,kind,amount,reference,reason,status,reviewed_at) values('${cid}','contractual',${o.cut},'LET-1','خدمة من غير موافقة','approved',${at(19)});` : '') };
}
function batch(entity, ref, status, from, to, sent, due) { const b = id(); return { id: b, sql: `insert into clinic_finance.entity_claim_batches(id,entity_id,reference,period_from,period_to,status,created_by,submitted_at,due_date) values('${b}','${entity}','${ref}',${day(from)},${day(to)},'${status}','${U(2)}',${sent == null ? 'null' : at(sent)},${due == null ? 'null' : day(-due)});` }; }
function drawnClaims() {
  const out = [`insert into public.contracting_entities values('${E.waha}','الواحة للتأمين','insurance'),('${E.naqaba}','نقابة المثال','unions'),('${E.riyada}','شركة الريادة','company'),('${E.nakheel}','صندوق النخيل','insurance');
    insert into clinic_finance.month_end_parties values('vezeeta','منصة تجربة',25,1); insert into clinic_finance.platform_audits values('vezeeta',7800,7800,'approved','2026-11-01');`];
  const add = x => { out.push(x.sql); return x; }, b = {}, c = {};
  b.oct = add(batch(E.waha, 'CLM-1021', 'submitted', 90, 60, 57, -12)); c.oct = add(claim(30000, { entity: E.waha, day: 80, batch: b.oct.id, collected: 10850, cut: 1150 })); add(claim(12000, { entity: E.waha, day: 70, batch: b.oct.id }));
  b.nov = add(batch(E.waha, 'CLM-1047', 'submitted', 59, 40, 39, 4)); add(claim(14400, { entity: E.waha, day: 50, batch: b.nov.id })); for (let i = 0; i < 10; i++) add(claim(1600, { entity: E.waha, day: 23 - i })); c.loose = add(claim(2000, { entity: E.waha, day: 5 }));
  b.ret = add(batch(E.naqaba, 'CLM-1030', 'returned', 70, 45, 40, 5)); add(claim(12000, { entity: E.naqaba, day: 60, batch: b.ret.id })); b.sub = add(batch(E.naqaba, 'CLM-1051', 'submitted', 44, 21, 20, 10)); add(claim(9700, { entity: E.naqaba, day: 30, batch: b.sub.id }));
  b.ok = add(batch(E.riyada, 'CLM-1060', 'approved', 28, 3, null, null)); add(claim(16500, { entity: E.riyada, day: 14, batch: b.ok.id })); add(claim(8200, { entity: E.nakheel, day: 10 }));
  c.old = add(claim(1500, { insurer: 'شركة قديمة ', day: 80 }));
  out.push(`insert into clinic_finance.claim_followups(claim_id,due_date,batch,note,next_date,created_at) values('${c.oct.id}',${day(12)},'CLM-1021','قالوا التحويل الأسبوع الجاي',${day(-3)},${at(6)});
    insert into clinic_reception.workspaces(id,mode) values('${U(880)}','live'),('${U(881)}','practice'); insert into clinic_reception.entities values('${U(882)}','${U(880)}','جهة','${E.waha}'),('${U(883)}','${U(880)}','جهة في الاستقبال',null),('${U(884)}','${U(881)}','تدريب','${E.waha}');
    insert into clinic_reception.invoices values('${U(885)}','${U(880)}',${at(8)}),('${U(886)}','${U(880)}',${at(33)}),('${U(887)}','${U(881)}',${at(3)}); insert into clinic_reception.claims(id,workspace_id,invoice_id,entity_id,amount,paid) values('${U(888)}','${U(880)}','${U(885)}','${U(882)}',2600,0),('${U(889)}','${U(880)}','${U(886)}','${U(883)}',1000,200),('${U(890)}','${U(881)}','${U(887)}','${U(884)}',999,0);`);
  return { sql: out.join('\n'), b, c };
}
module.exports = { CLAIMS, drawnClaims, claim, batch, E };
