// ci:fast
// mig 20261211300000 (owner 2026-12-11 «اتحصّل في وردية تانية … وردية مين؟ … مفهومش تواريخ»): every service of
// clinic_finance_day_movements lists 'allocations' — every amount covering it, any shift — with source, amount, at, here, method,
// receipt, who took it, the shift (cashier + opened_at) and, for patient credit, where the credit came from. Same live reception setup
// as tests/day-movements-sql.cjs (a 106 service invoice paid «LIVE-CASH» in admin 1's shift). The PR2b money-scope rename
// (20261205220500) is reproduced here as a plain pass-through wrapper so the patch hits the same kept body as on the server.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace('await boot()',"await boot(['reception_finance_corrections','finance_shift_movements'])").replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=`
const q=(sql,args)=>owner(sql,args);const rd=f=>require('fs').readFileSync(f,'utf8');
await db.exec('reset role');await db.exec(rd('supabase/migrations/20261126220000_day_movements.sql'));await db.exec(rd('supabase/migrations/20261129250000_day_movements_void_credit.sql'));
await db.exec(\`alter function public.clinic_finance_day_movements(uuid, date, date, uuid) rename to day_movements_before_money_scope;
 alter function public.day_movements_before_money_scope(uuid, date, date, uuid) set schema clinic_finance;
 create function public.clinic_finance_day_movements(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null)
 returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $w$ begin return clinic_finance.day_movements_before_money_scope(p_shift, p_from, p_to, p_cashier); end $w$;
 grant execute on function public.clinic_finance_day_movements(uuid, date, date, uuid) to authenticated;\`);
const M=rd('supabase/migrations/20261211300000_day_movements_allocations.sql'),R=rd('supabase/rollbacks/20261211300000_day_movements_allocations.rollback.sql');
await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const inv=s.invoices[0].id;const iv=(await q('select * from clinic_reception.invoices where id=$1',[inv]))[0];
const name=async n=>(await q('select name from public.admins where id=$1',[id(n)]))[0].name;
// 1) the receipt of this shift: payment, here, cash, who, which shift
await as(1);let d=await call('clinic_finance_day_movements',[]);let sv=d.visits.flatMap(x=>x.services).find(x=>x.id===iv.order_id);assert(sv,'service listed');
assert(Array.isArray(sv.allocations)&&sv.allocations.length>=1,'allocations listed');
let p=sv.allocations.find(a=>a.source==='payment');assert(p,'the payment');assert.equal(p.here,true,'taken in the shown shift');assert.equal(p.method,'cash');
assert.equal(+sv.allocations.reduce((t,a)=>t+ +a.amount,0),+sv.collected_total,'allocations add up to «اتحصّل»');
assert.equal(p.by,await name(1),'who took it');assert(p.shift&&p.shift.cashier===await name(1)&&p.shift.opened_at,'whose shift, opened when');assert(p.at,'when');
// 2) earlier patient credit (a voided service), then used on this service: not «another shift», but «credit» with where it came from
const je=(await q("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id,created_at) values($1,'service_void_credit',gen_random_uuid(),'x',jsonb_build_object('patient_id',$2::text),$3,now()+interval '30 seconds') returning id",[live,iv.patient_id,id(3)]))[0].id;
await q("insert into clinic_reception.journal_lines values($1,'4192',30,0),($1,'2150',0,30)",[je]);
await q("insert into clinic_reception.allocations(workspace_id,invoice_id,source,amount,created_at) values($1,$2,'credit',30,now()+interval '1 minute')",[live,inv]);
// 3) a real payment of another cashier's shift (admin 4, own open shift)
await as(1);const reg4=await call('clinic_finance_save_register',[null,'خزينة تانية (اختبار)',1000,'both']);
await q("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,opened_at) values($1,$2,gen_random_uuid(),0,now()-interval '1 hour')",[reg4,id(4)]);
const p4=(await q("insert into clinic_reception.payments(workspace_id,patient_id,method,amount,reference,created_by,created_at) values($1,$2,'pos',5,'OTHER-SHIFT',$3,now()+interval '2 minutes') returning id",[live,iv.patient_id,id(4)]))[0].id;
await q("insert into clinic_reception.allocations(workspace_id,invoice_id,payment_id,source,amount,created_at) values($1,$2,$3,'payment',5,now()+interval '2 minutes')",[live,inv,p4]);
await as(1);d=await call('clinic_finance_day_movements',[]);sv=d.visits.flatMap(x=>x.services).find(x=>x.id===iv.order_id);
const cr=sv.allocations.find(a=>a.source==='credit');assert(cr,'credit listed');assert.equal(cr.here,false);assert.equal(cr.method,null);assert.equal(cr.shift,null,'credit has no shift');
assert(cr.credit_from&&cr.credit_from.kind==='service_void_credit'&&cr.credit_from.at,'where the credit came from, and when');
const o=sv.allocations.find(a=>a.method==='pos');assert(o,'other shift payment listed');assert.equal(o.here,false);assert.equal(o.by,await name(4));
assert(o.shift&&o.shift.cashier===await name(4)&&o.shift.register==='خزينة تانية (اختبار)','its shift: cashier + register');
assert.deepEqual(sv.allocations.map(a=>a.source),['payment','credit','payment'],'in time order');
assert.equal(+sv.collected_total-+sv.collected_here,35,'old «another shift» difference = credit 30 + other shift 5');
// scope + read-only unchanged
await as(4);{const c=await call('clinic_finance_day_movements',[]);assert(!c.visits.some(v=>v.id===iv.visit_id),'admin 4 sees only his own shift receipts');}
await db.exec('reset role');await db.exec('begin read only');await as(1);await call('clinic_finance_day_movements',[]);await db.exec('reset role');await db.exec('rollback');
// rollback restores the old body (no allocations), re-apply works
await db.exec('reset role');await db.exec(R);await as(1);d=await call('clinic_finance_day_movements',[]);sv=d.visits.flatMap(x=>x.services).find(x=>x.id===iv.order_id);
assert(sv&&sv.allocations===undefined,'old shape back');
await db.exec('reset role');assert.equal((await db.query("select to_regclass('clinic_finance.day_movements_alloc_saved') t")).rows[0].t,null);
await db.exec(M);
await db.close();console.log('PASS day movements allocations: payment here (cash, who, shift + opened_at), patient credit (not «another shift», credit_from), other cashier shift (who, shift, register), time order, scope + read-only unchanged, re-apply refused, rollback restores, re-apply works.');})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'day-movements-alloc-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
