// 20261209400000 «خامات التجميل» (PGlite, real inventory / supplier / ledger chain from the reception-management-pilot fixture +
// the direct-invoice migrations): only the assigned doctor or inventory staff report; «قرب يخلص» = one low_stock alert + one
// pending purchase request (1 pack, last supplier, last cost) + bell notices to GM / FM / accountant; repeat = nothing new;
// «خلص» = the remaining ml consumed in her name (5123 ← 1131 at cost), no second request; auto below minimum once; the bell merge
// keeps the previous inbox; the bell keeps #1315's system alerts; the rollback restores the exact #1315 personal_home_inbox; the live dry-run carries the body verbatim.
const scenario=require('./reception-management-pilot.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
const M=mig('20261209400000_beauty_supplies_card.sql'),RB=fs.readFileSync('supabase/rollbacks/20261209400000_beauty_supplies_card.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/beauty-supplies-card-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('\ncommit;')).trim(),'live dry-run carries the exact migration body');
assert.ok(/\brollback;\s*$/.test(LIVE.trim()),'the live test ends in ROLLBACK');
assert.ok(!/clinic_finance\.post\(|insert into clinic_finance\.(lines|entries)/.test(M),'no hand-made postings (consumption posts through the existing usage trigger)');
(async()=>{const x=await scenario(true),{b}=x,{db,as,call,owner,id,key}=b;const ex=async q=>{await db.exec('reset role');return db.exec(q);};
for(const f of ['20261017194115_inventory_patient_supply.sql','20261017182845_inventory_invoice_expiry_pricing.sql','20261017190930_inventory_standard_markup_batch_codes.sql','20261122270000_inventory_supplies_flow.sql'])await ex(mig(f));
await ex(`alter table inventory_items add column if not exists patient_billable boolean not null default false;
alter table inventory_items add column if not exists pack_unit text not null default 'عبوة';
alter table inventory_requests add column if not exists staff_supply boolean not null default false;
create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,read_at timestamptz not null default now(),primary key(admin_id,notice_key));
create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $f$select jsonb_build_object('notices',jsonb_build_array(jsonb_build_object('key','task:x','type','task','id','x','at',now()-interval '1 hour','message','مهمة قديمة','read',false)),'unread',1,'limited',false)$f$;
grant execute on function public.personal_home_inbox() to authenticated;
insert into admins(id,name,role) values('350078a9-50c6-48cf-878b-b7bbc8d4f979','د. خلود','sono_doctor');`);
// the live chain first: #1315 «تنبيه النظام» (20261209200000) wraps the bell, then ours goes on top of it
await ex("create table if not exists public.admin_extra_roles(admin_id uuid,role text);");
await ex(mig('20261209200000_system_alert_notices.sql'));
assert.match((await owner("select pg_get_functiondef('public.personal_home_inbox()'::regprocedure) d"))[0].d,/system_alert_inbox_merge/);
const inboxDef=async()=>(await owner("select md5(pg_get_functiondef('public.personal_home_inbox()'::regprocedure)) d"))[0].d;
const before=await inboxDef();
await ex(M);await assert.rejects(()=>ex(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const DR='350078a9-50c6-48cf-878b-b7bbc8d4f979',central='00000000-0000-4000-8000-000000000001';
const asDr=async()=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[DR]);await db.exec('set role authenticated');};
assert.equal(+(await owner('select count(*) n from beauty_supply_doctors where admin_id=$1',[DR]))[0].n,1,'seeded with Dr. Khuloud');
// fixture: supplier + 2 beauty items + 1 billable item in the same category, received through «فاتورة مورد مباشرة»
await as(1);const sup=await call('inventory_save_supplier',[null,'lenos','01010233660','',true]);
const mk=async n=>call('inventory_save_catalog',[central,'item',{p_id:null,p_sku:'',p_name:n,p_category:'خامات التجميل',p_base_unit:'ml',p_units_per_pack:250,p_minimum:50,p_markup:0,p_sale_price:0,p_use_standard_markup:false}]);
const g1=await mk('GEL CARBOXY 1'),g2=await mk('مون لايت'),bill=await mk('صنف بيتحاسب');
await owner('update inventory_items set patient_billable=true where id=$1',[bill]);
await call('inventory_direct_invoice',['save',{supplier_id:sup,location_id:central,reference:'LENOS-T1',invoice_date:new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'}),document_url:'',token:key(),
  lines:[{item_id:g1,quantity:250,package_cost:1200},{item_id:g2,quantity:250,package_cost:230},{item_id:bill,quantity:250,package_cost:10}]}]);
// who sees / reports
await asDr();let card=await call('beauty_supplies_card');assert.equal(card.allowed,true);assert.equal(card.doctor,true);
assert.deepEqual(card.items.map(i=>i.name).sort(),['GEL CARBOXY 1','مون لايت'].sort(),'only session consumables (not billable) of the category');
const c1=card.items.find(i=>i.id===g1);assert.equal(+c1.remaining,250);assert.equal(c1.supplier,'lenos');assert.equal(c1.unit,'ml');assert.equal(c1.request,null);
for(const n of [4,2]){await as(n);const c=await call('beauty_supplies_card');assert.equal(c.allowed,false);assert.deepEqual(c.items,[]);
  await assert.rejects(()=>call('beauty_supplies_report',[g1,'low']),e=>e.code==='42501','refused '+n);}
await as(1);card=await call('beauty_supplies_card');assert.equal(card.allowed,true);assert.equal(card.doctor,false,'inventory staff may report but the card is the doctor\'s');
await asDr();await assert.rejects(()=>call('beauty_supplies_report',[bill,'low']),/مش من خامات التجميل/);
await assert.rejects(()=>call('beauty_supplies_report',[g1,'x']),/إجراء غير معروف/);
// «قرب يخلص»
const r1=await call('beauty_supplies_report',[g1,'low']);assert.equal(r1.request_created,true);assert.equal(r1.alert_created,true);assert.equal(r1.supplier,'lenos');assert.equal(+r1.consumed,0);
const rq=(await owner('select r.status,r.request_type,r.requester_id,r.supplier_name,l.quantity,l.package_cost,l.requested_unit_cost from inventory_requests r join inventory_request_lines l on l.request_id=r.id where r.id=$1',[r1.request_id]))[0];
assert.deepEqual([rq.status,rq.request_type,rq.requester_id,rq.supplier_name,+rq.quantity,+rq.package_cost,+rq.requested_unit_cost],['pending','purchase',DR,'lenos',250,1200,4.8]);
const notes=await owner('select n.recipient_admin_id,a.role from beauty_supply_notices n join admins a on a.id=n.recipient_admin_id where n.request_id=$1 order by a.role',[r1.request_id]);
assert.deepEqual(notes.map(n=>n.role),['accountant','financial_manager','general_manager'],'Shorouk (GM) + accounts');
const r2=await call('beauty_supplies_report',[g1,'low']);assert.equal(r2.request_id,r1.request_id);assert.equal(r2.request_created,false);assert.equal(r2.alert_created,false);
assert.equal(+(await owner("select count(*) n from inventory_alerts where item_id=$1 and alert_type='low_stock' and resolved_at is null",[g1]))[0].n,1);
assert.equal(+(await owner('select count(*) n from beauty_supply_notices where item_id=$1',[g1]))[0].n,3,'no duplicate notices');
card=await call('beauty_supplies_card');assert.equal(card.items.find(i=>i.id===g1).request.status,'pending');assert.equal(card.items.find(i=>i.id===g1).alert,true);
// the bell: FM → accounting tab, GM → the request; the previous inbox (task + #1315 system alert) stays; read marks work
await owner("select ops_private.system_alert_fanout('bridge_down','ربط مسا وقع')");
await as(3);let inbox=await call('personal_home_inbox');let n=inbox.notices.find(z=>/^bsn:/.test(z.key));
assert(n&&n.type==='tab'&&n.id==='accounting'&&/GEL CARBOXY 1/.test(n.message)&&/قرب يخلص/.test(n.message)&&n.read===false);assert(inbox.notices.some(z=>z.key==='task:x'));assert(inbox.notices.some(z=>/^sys:/.test(z.key)&&z.type==='sys_alert'),'system alert still in the bell');assert.equal(inbox.unread,3);
await owner('insert into personal_notice_reads(admin_id,notice_key) values($1,$2)',[id(3),n.key]);inbox=await call('personal_home_inbox');assert.equal(inbox.unread,2);
const gm=(await owner("select id from admins where role='general_manager' limit 1"))[0].id;
await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[gm]);await db.exec('set role authenticated');
inbox=await call('personal_home_inbox');n=inbox.notices.find(z=>/^bsn:/.test(z.key));assert(n&&n.type==='inventory_request'&&n.id===r1.request_id);
await asDr();inbox=await call('personal_home_inbox');assert(!inbox.notices.some(z=>/^bsn:/.test(z.key)),'the reporter gets no notice of her own report');
// «خلص»: consumes the remaining 250 ml in her name, posts 5123 ← 1131 = 1200 via the usage trigger, no second request
const entriesBefore=+(await owner('select count(*) n from clinic_finance.entries'))[0].n;
const r3=await call('beauty_supplies_report',[g1,'empty']);assert.equal(+r3.consumed,250);assert.equal(+r3.remaining,0);assert.equal(r3.request_id,r1.request_id);assert.equal(r3.request_created,false);
const mv=await owner("select created_by,quantity_delta,movement_type,location_id from inventory_movements where item_id=$1 and movement_type='issue'",[g1]);
assert.equal(mv.length,1);assert.equal(mv[0].created_by,DR);assert.equal(+mv[0].quantity_delta,-250);assert.equal(mv[0].location_id,central);
const use=await owner("select l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='inventory_usage' and e.source_id=(select id from inventory_movements where item_id=$1 and movement_type='issue') order by l.account",[g1]);
assert.deepEqual(use.map(u=>[u.account,+u.debit,+u.credit]),[['1131',0,1200],['5123',1200,0]]);
assert.equal(+(await owner('select count(*) n from clinic_finance.entries'))[0].n,entriesBefore+1);
const r4=await call('beauty_supplies_report',[g1,'empty']);assert.equal(+r4.consumed,0,'nothing left: nothing consumed twice');
assert.equal(+(await owner("select count(*) n from inventory_requests r join inventory_request_lines l on l.request_id=r.id where l.item_id=$1",[g1]))[0].n,2,'invoice order + one request');
// auto below minimum (by someone else, through the normal store issue), once
await as(1);await call('inventory_consume_at',[central,g2,150,'issue','صرف للجلسات']);
assert.equal(+(await owner('select count(*) n from beauty_supply_notices where item_id=$1',[g2]))[0].n,0,'100 ml left ≥ 50: nothing');
await call('inventory_consume_at',[central,g2,60,'issue','صرف للجلسات']);
const auto=await owner("select r.id,r.requester_id,r.note from inventory_requests r join inventory_request_lines l on l.request_id=r.id where l.item_id=$1 and r.status='pending'",[g2]);
assert.equal(auto.length,1);assert.equal(auto[0].requester_id,id(1));assert.match(auto[0].note,/نزل عن الحد الأدنى/);
await call('inventory_consume_at',[central,g2,10,'issue','صرف للجلسات']);
assert.equal(+(await owner("select count(*) n from inventory_requests r join inventory_request_lines l on l.request_id=r.id where l.item_id=$1 and r.status='pending'",[g2]))[0].n,1,'never twice');
assert.equal(+(await owner("select count(*) n from inventory_alerts where item_id=$1 and alert_type='low_stock' and resolved_at is null",[g2]))[0].n,1);
// rollback restores the exact previous bell
await ex(RB);assert.equal(await inboxDef(),before);
assert.equal((await owner("select to_regclass('public.beauty_supply_notices') t"))[0].t,null);
assert.equal(+(await owner("select count(*) n from pg_trigger where tgname='zz_beauty_supplies_auto'"))[0].n,0);
await as(3);inbox=await call('personal_home_inbox');assert(inbox.notices.some(z=>z.key==='task:x'));assert(inbox.notices.some(z=>/^sys:/.test(z.key)),'system alerts after rollback');assert(!inbox.notices.some(z=>/^bsn:/.test(z.key)));
await ex(M);
console.log('PASS beauty supplies card: doctor/inventory staff only (reception, accountant refused), low = alert + 1-pack request from lenos at last cost + notices to GM/FM/accountant, repeat = nothing new, empty = remaining ml consumed in her name (5123 ← 1131) without a second request, auto below 50 ml once, bell merge, rollback exact, live body verbatim.');
process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
