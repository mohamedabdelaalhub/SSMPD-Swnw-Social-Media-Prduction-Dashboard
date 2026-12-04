// ci:fast
// Zamzam step 1 — branch dimension (PGlite): existing rows become Sono in place, Sono numbering continues, staff see only their
// branch, money is stamped from the register (never from the client), one main treasury per branch, cross-branch collection and
// transfers refused, inter-branch current account nets to zero with an independent approver, per-branch report scoping.
const boot=require('./helpers/clinic-finance.cjs'),fs=require('fs'),assert=require('assert/strict');
const SONO='00000000-0000-4000-8000-000000000002',KZ='0c000000-0000-4000-8000-00000000000c',ZM='b0000000-0000-4000-8000-000000000002',GR='b0000000-0000-4000-8000-000000000003';
(async()=>{const x=await boot(['clinic_doctor_settlements','clinic_supplier_finance','clinic_bank_insurance','clinic_payroll_assets_tax','clinic_opening_reports','clinic_booking_advances','clinic_legacy_assets','clinic_register_directions_payments']),{db,as,fin,key,id,owner,call}=x;
const mig=p=>fs.readFileSync('supabase/migrations/'+p,'utf8');
for(const p of ['20261017212113_clinic_ledger_chart_actions.sql','20261018205000_accountant_chart_treasury.sql'])await db.exec(mig(p));
// The real reception document counters (only the numbering part of 20261119030000) so continuity is tested against the real function.
const num=mig('20261119030000_reception_invoice_receipt_numbers.sql');await db.exec('create schema if not exists clinic_reception;'+num.slice(num.indexOf('create table clinic_reception.doc_counters'),num.indexOf('alter table clinic_reception.payments')));
const year=Number(new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric'}).format(new Date()));
await owner("select clinic_reception.next_doc_no('INV'),clinic_reception.next_doc_no('INV'),clinic_reception.next_doc_no('RC')");
// ── today's single-branch data, created BEFORE the migration ──
const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p)=>fin('treasury_command',[a,p,key()]);await as(1);
let parent=null;for(let level=1;level<=5;level++){const a=await chart('account_create',{code:'01'+'01'.repeat(level-1),name:'مستوى '+level,kind:'asset',parent_code:parent,is_postable:level===5});parent=a.code;}
for(const c of ['0101010102','0101010103','0101010104'])await chart('account_create',{code:c,name:'خزينة '+c,kind:'asset',parent_code:'01010101'});
const sonoMain=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
await as(3);const shift=await fin('open_shift',[sonoMain.id,key()]);
const inv=await fin('invoice',['INV-OLD-1','P-1','خدمة قديمة',400,key()]);await fin('collect',[inv,shift,'cash',400,'RC-OLD-1',key()]);
const before=await owner('select count(*)::int n from clinic_finance.entries');assert(before[0].n>0);
// existing live shape: a second inventory branch (Kazan) and the «بيانات الشركة والفروع» tables
await db.exec('reset role');await db.exec(`insert into public.inventory_branches(id,name) values('${KZ}','فرع مول كازان');
create table public.org_company(id smallint primary key default 1,legal_name_ar text not null default '',cr_number text not null default '',tax_card_number text not null default '');insert into public.org_company(id,cr_number,tax_card_number) values(1,'','758-688-423');
create table public.org_documents(id uuid primary key default gen_random_uuid(),branch_id uuid references public.inventory_branches(id),doc_type text,doc_number text not null default '',created_at timestamptz not null default now());
insert into public.org_documents(branch_id,doc_type,doc_number) values('${SONO}','license','LIC-HA-7')`);
// ── apply (and refuse a re-run) ──
await owner('select 1');await db.exec(mig('20261204230000_branches_foundation.sql'));await assert.rejects(()=>db.exec(mig('20261204230000_branches_foundation.sql')),/من قبل/);await db.exec('rollback');
for(const t of ['registers','shifts','entries','lines','invoices','payments'])assert.deepEqual((await owner(`select distinct branch_id::text b from clinic_finance.${t}`)).map(r=>r.b),[SONO],t+' backfilled to Sono');
// rollback restores the single-branch shape, then the migration applies again
await db.exec(fs.readFileSync('supabase/rollbacks/20261204230000_branches_foundation.rollback.sql','utf8'));
assert.equal((await owner("select count(*)::int n from information_schema.columns where column_name='branch_id' and table_schema in('clinic_finance','clinic_reception')"))[0].n,0);
assert.match((await owner("select indexdef from pg_indexes where indexname='treasury_one_main'"))[0].indexdef,/\(treasury_kind\)/,'single main rule restored');
await db.exec(mig('20261204230000_branches_foundation.sql'));
// ── numbering: Sono continues the same counters, Zamzam starts its own ──
assert.equal((await owner(`select public.branch_doc_no('${SONO}','INV') v`))[0].v,`INV-${year}-000003`);
assert.equal((await owner(`select public.branch_doc_no('${ZM}','INV') v`))[0].v,`ZM-INV-${year}-000001`);
assert.equal((await owner(`select public.branch_doc_no('${ZM}','INV') v`))[0].v,`ZM-INV-${year}-000002`);
assert.equal((await owner(`select public.branch_doc_no('${SONO}','RC') v`))[0].v,`RC-${year}-000002`);
await as(2);await assert.rejects(()=>call('branch_doc_no',[ZM,'INV']),/permission denied/);
// ── visibility: staff = own branch only; owner/GM = all ──
let ctx=await call('branches_context');assert.deepEqual(ctx.branches.map(b=>b.id),[SONO]);assert.equal(ctx.can_switch,false);assert.equal(ctx.active_branch_id,SONO);assert.equal(ctx.company.tax_number,'758-688-423');assert.equal(ctx.branches[0].license_no,'LIC-HA-7');assert.equal(ctx.company.group_name_ar,'مجموعة سونو الطبية');
await assert.rejects(()=>call('set_active_branch',[ZM]),/صلاحية/);await assert.rejects(()=>call('branches_admin',['set_admin_branches',{admin_id:id(2),branch_ids:[ZM]}]),/صلاحية/);
await as(1);ctx=await call('branches_context');assert.deepEqual(ctx.branches.map(b=>b.id),[SONO,ZM,GR],'Kazan has no finance setup');assert.equal(ctx.can_switch,true);assert.equal(ctx.active_branch_id,null);
await assert.rejects(()=>owner(`select public.branch_doc_no('${KZ}','INV')`),/غير موجود/,'no numbering for Kazan');
assert.equal((await owner(`select count(*)::int n from public.inventory_branches where id='${KZ}' and name='فرع مول كازان'`))[0].n,1,'Kazan row untouched');await as(1);await assert.rejects(()=>call('set_active_branch',[KZ]),/صلاحية/);
assert.equal((await owner(`select count(*)::int n from public.inventory_branches where name in('زمزم','إدارة المجموعة')`))[0].n,2,'Zamzam + group office added to the existing branch list');
// ── one main treasury per branch ──
ctx=await call('set_active_branch',[ZM]);assert.equal(ctx.active_branch_id,ZM);
const zmMain=await treasury('register_save',{name:'الخزينة الرئيسية — زمزم',treasury_kind:'main',account_code:'0101010102',assigned_to:id(2),limit:1000});
assert.equal((await owner('select branch_id::text b from clinic_finance.registers where id=$1',[zmMain.id]))[0].b,ZM);
await assert.rejects(()=>treasury('register_save',{name:'رئيسية تانية — زمزم',treasury_kind:'main',account_code:'0101010103',assigned_to:id(1)}),/unique|duplicate/);
const zmSub=await treasury('register_save',{name:'خزينة مكتب الدخول',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(2),parent_register_id:zmMain.id});
assert.equal((await owner('select branch_id::text b from clinic_finance.registers where id=$1',[zmSub.id]))[0].b,ZM,'child treasury follows its parent');
await call('set_active_branch',[null]);
// ── Zamzam staff: documents stamped Zamzam, cannot see or touch Sono ──
await call('branches_admin',['set_admin_branches',{admin_id:id(2),branch_ids:[ZM]}]);
await as(2);ctx=await call('branches_context');assert.deepEqual(ctx.branches.map(b=>b.id),[ZM]);assert.equal(ctx.active_branch_id,ZM);
const zmShift=await fin('open_shift',[zmMain.id,key()]);assert.equal((await owner('select branch_id::text b from clinic_finance.shifts where id=$1',[zmShift]))[0].b,ZM);
await as(2);const zmInv=await fin('invoice',['ZM-INV-T1','P-2','كشف زمزم',300,key()]);assert.equal((await owner('select branch_id::text b from clinic_finance.invoices where id=$1',[zmInv]))[0].b,ZM);
await as(2);await fin('collect',[zmInv,zmShift,'cash',300,'ZM-RC-T1',key()]);
const zmEntries=await owner(`select distinct e.branch_id::text b from clinic_finance.entries e where e.shift_id=$1`,[zmShift]);assert.deepEqual(zmEntries.map(r=>r.b),[ZM]);
// cross-branch collection refused (Zamzam invoice from a Sono drawer)
await as(1);const zmInv2=await call('set_active_branch',[ZM]).then(()=>fin('invoice',['ZM-INV-T2','P-3','تحليل زمزم',100,key()]));await call('set_active_branch',[null]);
await as(3);await assert.rejects(()=>fin('collect',[zmInv2,shift,'cash',100,'X-RC',key()]),/فرع تاني/);
// branch of a money row is immutable
await assert.rejects(()=>owner(`update clinic_finance.entries set branch_id='${ZM}' where shift_id='${shift}'`),/ثابت/);
// moving a used treasury refused
await as(1);await assert.rejects(()=>call('branches_admin',['move_register',{register_id:sonoMain.id,branch_id:ZM}]),/ورديات/);
// ── inter-branch current account ──
const move=await fin('interbranch',['request',{from_branch:SONO,to_branch:ZM,amount:1200,from_account:'4110',to_account:'5216',reason:'تحاليل مرضى زمزم في معمل سونو',evidence:'IB-1'},key()]);
assert.equal(move.status,'pending');
await assert.rejects(()=>fin('interbranch',['approve',{id:move.id},key()]),/بنفسك/);
await as(3);await assert.rejects(()=>fin('interbranch',['approve',{id:move.id},key()]),/الفرعين/,'Sono-only reviewer cannot approve');
await as(1);await call('branches_admin',['set_admin_branches',{admin_id:id(3),branch_ids:[SONO,ZM]}]);
await as(3);const done=await fin('interbranch',['approve',{id:move.id,note:'تمام'},key()]);assert.equal(done.status,'approved');
const ib=await owner(`select l.branch_id::text b,sum(l.debit-l.credit)::numeric s from clinic_finance.lines l where l.account='1180' group by 1 order by 1`);
assert.deepEqual(ib.map(r=>[r.b,Number(r.s)]),[[SONO,1200],[ZM,-1200]]);
assert.equal((await owner(`select count(*)::int n from (select entry_id from clinic_finance.lines group by entry_id having sum(debit-credit)<>0) z`))[0].n,0,'all entries balanced');
await assert.rejects(()=>db.exec(fs.readFileSync('supabase/rollbacks/20261204230000_branches_foundation.rollback.sql','utf8')),/فرع|another branch|inter-branch/,'rollback refuses once other branches have data');await db.exec('rollback');await as(3);
await assert.rejects(()=>fin('interbranch',['request',{from_branch:SONO,to_branch:ZM,amount:5,from_account:'1111',to_account:'5216',reason:'كاش مباشر',evidence:'X'},key()]),/check|interbranch/,'cash never moves through 1180');
// ── per-branch report ──
const [from,to]=x.range;await as(1);let rep=await fin('branch_report',[from,to,null]);
const sono=rep.branches.find(b=>b.id===SONO),zm=rep.branches.find(b=>b.id===ZM);
assert.equal(Number(sono.interbranch_balance),1200);assert.equal(Number(zm.interbranch_balance),-1200);assert.equal(Number(rep.company.interbranch_total),0);
assert.equal(Number(zm.income),300+100);assert.equal(Number(zm.expense),1200);assert.equal(Number(sono.income),400+1200);
assert.equal(rep.treasuries.filter(t=>t.branch_id===ZM).length,2);
await as(2);rep=await fin('branch_report',[from,to,null]);assert.deepEqual(rep.branches.map(b=>b.id),[ZM]);assert.equal(rep.company,null);
assert(rep.treasuries.every(t=>t.branch_id===ZM));await assert.rejects(()=>fin('branch_report',[from,to,SONO]),/صلاحية/);
await db.exec('reset role;set role anon');await assert.rejects(()=>db.query('select public.branches_context()'),/permission denied/);
await db.close();console.log('PASS branches foundation: in-place Sono backfill, numbering continuity, staff isolation, register-stamped money, one main per branch, cross-branch guards, inter-branch nets to zero, per-branch report');
})().catch(e=>{console.error(e);process.exitCode=1;});
