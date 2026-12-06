// ci:fast
// «مستحقات الدكاترة»: opening + accrued − adjustments − paid = closing, for every row (reports audit fix 3, owner 2026-12-06).
// The previous report body is stubbed with the live 2026-12-06 figures; the balance helpers read real-shaped tables.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG='supabase/migrations/20261206213200_report_doctor_dues_balances.sql',RB='supabase/rollbacks/20261206213200_report_doctor_dues_balances.rollback.sql';
(async()=>{const db=new PGlite();
await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
create table clinic_reception.workspaces(id uuid primary key,mode text);
create table clinic_reception.providers(id uuid primary key,workspace_id uuid,doctor_key text);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,dimensions jsonb,created_at timestamptz);
create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
create table clinic_finance.doctor_payouts(doctor_key text,gross numeric,status text,created_at timestamptz);
create table public.fixture(ord int,r jsonb);
create function public.report_doctor_dues(p_from date,p_to date,p_branch uuid default null,p_provider uuid default null) returns jsonb language sql stable as
 $$select jsonb_build_object('rows',(select jsonb_agg(r order by ord) from public.fixture),'lines','[]'::jsonb,'totals',jsonb_build_object('accrued',1,'paid',2),'options','{}'::jsonb)$$;
insert into clinic_reception.workspaces values('00000000-0000-0000-0000-0000000000a1','live'),('00000000-0000-0000-0000-0000000000a2','trial');
insert into clinic_reception.providers values('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1','DINA'),
 ('00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000a1','SAMA'),('00000000-0000-0000-0000-0000000000d3','00000000-0000-0000-0000-0000000000a1','ALI'),
 ('00000000-0000-0000-0000-0000000000d4','00000000-0000-0000-0000-0000000000a2','DINA');`);
const line=async(prov,ws,at,credit,debit=0,acc='2120')=>{const j=(await db.query(`insert into clinic_reception.journal(workspace_id,dimensions,created_at) values($1,jsonb_build_object('provider_id',$2::text),$3::timestamptz) returning id`,[ws,prov,at])).rows[0].id;
 await db.query(`insert into clinic_reception.journal_lines values($1,$2,$3,$4)`,[j,acc,debit,credit]);};
const L='00000000-0000-0000-0000-0000000000a1';
// د. دينا: 40 accrued on 2026-12-06 (after the period) → today's balance 40, end-of-period balance 0.
await line('00000000-0000-0000-0000-0000000000d1',L,'2026-12-06 10:00+02',40);
await line('00000000-0000-0000-0000-0000000000d4','00000000-0000-0000-0000-0000000000a2','2026-12-07 10:00+02',999);   // trial workspace: ignored
// د. سما: 144 accrued after the period and a 140 payout at 2026-12-05 22:33 UTC = 2026-12-06 00:33 Cairo (after the period).
await line('00000000-0000-0000-0000-0000000000d2',L,'2026-12-06 11:00+02',144);
await db.exec(`insert into clinic_finance.doctor_payouts values('SAMA',140,'approved','2026-12-05 22:33+00'),('SAMA',800,'approved','2026-11-20 10:00+02'),
 ('ALI',300,'approved','2026-12-05 22:56+00'),('ALI',50,'rejected','2026-12-06 10:00+02');`);
await db.query(`insert into public.fixture values
 (1,'{"provider_id":"d1","doctor":"د.دينا","doctor_key":"DINA","accrued":10775,"adjustments":3800,"paid":6975,"balance":40}'),
 (2,'{"provider_id":"d2","doctor":"د.سما","doctor_key":"SAMA","accrued":1280,"adjustments":0,"paid":800,"balance":484}'),
 (3,'{"provider_id":"d3","doctor":"د.أحمد علي","doctor_key":"ALI","accrued":300,"adjustments":0,"paid":0,"balance":0}'),
 (4,'{"provider_id":"d5","doctor":"دكتور من غير كود","doctor_key":null,"accrued":100,"adjustments":0,"paid":0,"balance":null}')`);
await db.exec(fs.readFileSync(MIG,'utf8'));
const r=(await db.query(`select public.report_doctor_dues('2026-11-01','2026-12-05',null,null) v`)).rows[0].v;
const by=n=>r.rows.find(x=>x.doctor===n),N=x=>x==null?null:Number(x);
assert.deepEqual(r.rows.map(x=>x.doctor),['د.دينا','د.سما','د.أحمد علي','دكتور من غير كود'],'order kept');
assert.equal(N(by('د.دينا').closing_balance),0,'accrual after the period is not in the end-of-period balance');assert.equal(N(by('د.دينا').opening_balance),0);
assert.equal(N(by('د.دينا').balance),40,'today\'s balance unchanged');
assert.equal(N(by('د.سما').closing_balance),480,'484 − 144 after + 140 paid after (Cairo date)');assert.equal(N(by('د.سما').opening_balance),0);
assert.equal(N(by('د.أحمد علي').closing_balance),300,'payout at 00:56 Cairo on 12-06 is after the period; rejected payouts ignored');assert.equal(N(by('د.أحمد علي').opening_balance),0);
assert.equal(by('دكتور من غير كود').closing_balance,null);assert.equal(by('دكتور من غير كود').opening_balance,null);
for(const x of r.rows.filter(x=>x.closing_balance!=null))
  assert.equal(Math.round((N(x.opening_balance)+N(x.accrued)-N(x.adjustments)-N(x.paid))*100)/100,N(x.closing_balance),'row adds up: '+x.doctor);
assert.equal(N(r.totals.closing_balance),780);assert.equal(N(r.totals.opening_balance),0);assert.equal(N(r.totals.accrued),1,'old totals kept');
assert.deepEqual(r.lines,[]);assert.ok(r.options,'other keys kept');
// rule 11, run-twice guard, grants, rollback
assert.equal((await db.query(`select (public.report_doctor_dues_before_balances('2026-11-01','2026-12-05',null,null)->'rows'->0->>'balance') b`)).rows[0].b,'40');
await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/من قبل/);await db.exec('rollback');
await assert.rejects(()=>db.exec("set role authenticated;select public.report_doctor_dues_before_balances('2026-11-01','2026-12-05',null,null)"),/permission denied/);await db.exec('reset role');
await db.exec(fs.readFileSync(RB,'utf8'));
assert.equal((await db.query(`select (public.report_doctor_dues('2026-11-01','2026-12-05',null,null)->'rows'->0) ? 'closing_balance' k`)).rows[0].k,false,'rollback restores the old body');
// the live-rollback test carries the migration body verbatim and ends in ROLLBACK
{const M=fs.readFileSync(MIG,'utf8'),Lv=fs.readFileSync('tests/report-doctor-dues-balances-live-rollback.sql','utf8');const body=M.slice(M.indexOf('\nbegin;\n')+1,M.lastIndexOf('\ncommit;')+1);
 assert.ok(body.length>500&&Lv.includes(body),'live file has the migration body verbatim');assert.ok(/\nrollback;\n$/.test(Lv));assert.ok(!/^commit;/m.test(Lv));}
console.log('report doctor dues balances: ok');
})().catch(e=>{console.error(e);process.exit(1);});
