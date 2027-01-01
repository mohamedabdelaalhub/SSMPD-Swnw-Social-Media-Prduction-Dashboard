// ci:fast
// 20270103100000 «تسجيل هالك القسم» (public.nurse_waste) on PGlite, over the LIVE reception chain that tests/supplies-performer-vitals-sql.cjs builds (real stock, stores, ledger and people; invented names).
// Covers: who records, who reviews and who is refused; the stores of a section, of an assigned person and of another branch; stock down at once; the same movement row and the same
// ledger entry as the keeper's «تسجيل هالك»; two batches; an expired batch; a chosen batch; never below zero; a token used twice; «تمت المراجعة»; «غير صحيح» (reason, part, never more, once);
// no price key; the closed day; the table and helpers closed; the live dry-run file; the exact rollback.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const SRC = fs.readFileSync(path.join(__dirname, 'supplies-performer-vitals-sql.cjs'), 'utf8'), MARK = '// A) gate + scope';
assert(SRC.includes(MARK) && SRC.includes('async function bodyFn(){'), 'supplies-performer-vitals-sql.cjs markers moved; update this test');
const scenario = `
const R=f=>require('fs').readFileSync(f,'utf8'),V='20270103100000_nurse_waste_entry',up=R('supabase/migrations/'+V+'.sql'),down=R('supabase/rollbacks/'+V+'.rollback.sql'),live_=R('tests/nurse-waste-entry-live-rollback.sql');
const cut=(s,m)=>s.split('-- >>> '+m+' >>>\\n')[1].split('-- <<< '+m+' <<<')[0];
assert.equal(cut(live_,'body').trim(),cut(up,'body').trim(),'the live test holds the migration body');assert.equal(cut(live_,'rollback').trim(),cut(down,'rollback').trim(),'and the rollback body');
await db.exec('reset role;'+R('supabase/migrations/20261214120000_dental_open_pack.sql'));await as(1);
// what this chain does not have yet; the text of the live files where it is short
await db.exec(\`reset role;
 alter table clinic_reception.orders add column if not exists performed_by uuid references public.admins(id);
 alter table clinic_reception.services add column if not exists nursing boolean not null default false;
 alter table clinic_reception.workspaces add column if not exists branch_id uuid;
 alter table public.inventory_items add column if not exists pricing_kind text not null default 'supply';
 alter table clinic_finance.entries add column if not exists branch_id uuid;
 create or replace function public.branch_read_ids() returns uuid[] language sql stable as $f$ select nullif(current_setting('t.branch', true), '')::uuid[] $f$;
 create or replace function public.write_branch_id() returns uuid language sql stable as $f$ select coalesce((nullif(current_setting('t.branch', true), '')::uuid[])[1], (select l.branch_id from public.inventory_locations l where l.id = '0a000000-0000-4000-8000-000000000001')) $f$;
 create or replace function public.t_stamp() returns trigger language plpgsql as $f$ begin new.branch_id := coalesce(new.branch_id, nullif(current_setting('clinic_finance.entry_branch', true), '')::uuid, public.write_branch_id()); return new; end $f$;
 create trigger t_stamp before insert on clinic_finance.entries for each row execute function public.t_stamp();\`);
if(!(await q("select to_regclass('clinic_reception.patient_supplies') t"))[0].t){const f=R('supabase/migrations/20261017194115_inventory_patient_supply.sql'),i=f.indexOf('create table clinic_reception.patient_supplies');await db.exec('reset role;'+f.slice(i,f.indexOf('\\n);',i)+3));}
if(!(await q("select to_regclass('clinic_reception.visit_usage') t"))[0].t){const f=R('supabase/migrations/20261122270000_inventory_supplies_flow.sql');await db.exec('reset role;'+f.slice(f.indexOf('create table clinic_reception.visit_usage('),f.indexOf('create function public.clinic_reception_visit_usage(')));}
if(!(await q("select to_regprocedure('clinic_reception.is_consultation(uuid)') t"))[0].t){const f=R('supabase/migrations/20261127210000_consult_no_approval.sql');await db.exec('reset role;'+f.slice(f.indexOf('create function clinic_reception.is_consultation'),f.indexOf('create function clinic_reception.payer_contract_check(')));}
await as(1);
await assert.rejects(()=>db.exec('reset role;'+up),/تطبيق شاشات المخازن/);await db.exec('rollback;reset role;'+R('supabase/migrations/20261227190000_head_nurse_stores.sql')+R('supabase/migrations/20261229840000_nursing_my_use.sql'));await as(1);
const snap_=async()=>(await q("select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance') and p.prokind='f' order by 1"));
const before=await snap_();
// a function this file leans on and that is no longer the one it was written on stops the file, and nothing is applied
for(const [f,re] of [['clinic_finance.post_waste()',/post_waste/],['clinic_finance.stock_consume_base(uuid,uuid,numeric,text,text,text,text,uuid)',/stock_consume_base/],['clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])',/stores_ops/]]){
 const d=(await q('select pg_get_functiondef($1::regprocedure) d',[f]))[0].d;await db.exec('reset role;'+d.replace(/(AS \\$[a-z]*\\$)/i,'$1\\n'));await assert.rejects(()=>db.exec(up),e=>re.test(e.message)||assert.fail(f+': '+e.message));await db.exec('rollback;'+d);await as(1);assert.equal((await q("select to_regclass('clinic_reception.nurse_waste_entries') t"))[0].t,null);}
assert.deepEqual(await snap_(),before);
await db.exec('reset role;'+up);await assert.rejects(()=>db.exec('reset role;'+up),/من قبل/);await db.exec('rollback');await as(1);
const W=async(n,a,p)=>{await as(n);try{return await call('nurse_waste',[a,p||{}]);}finally{await as(1);}};
const tok=()=>require('crypto').randomUUID(),uuid0='0f000000-0000-4000-8000-000000000001';

// ---------- who: 51 dental nurse, 52 general nurse, 53 / 54 / 56 others of the chain, 55 head nurse
const roleOf=async n=>(await q('select role from public.admins where id=$1',[id(n)]))[0].role;
await q("update public.admins set name='ممرضة أسنان تجربة' where id=$1",[id(51)]);
assert.deepEqual([await roleOf(51),await roleOf(52),await roleOf(55)],['nursing','nursing','head_nursing']);
const keep53=await roleOf(53);
for(const ro of ['doctor_assistant','sono_doctor','reception','accountant','financial_manager','general_manager','super_admin']){await q('update public.admins set role=$2 where id=$1',[id(53),ro]);
 for(const a of ['context','save'])await assert.rejects(()=>W(53,a),/للتمريض فقط/,ro+' '+a);for(const a of ['seen','wrong'])await assert.rejects(()=>W(53,a),/لرئيس التمريض/,ro+' '+a);
 if(/general|super/.test(ro))assert.equal((await W(53,'list')).can_review,false,ro+' looks only');else await assert.rejects(()=>W(53,'list'),/لرئيس التمريض والإدارة/,ro);}
await q('update public.admins set role=$2 where id=$1',[id(53),keep53]);
for(const a of ['list','seen','wrong'])await assert.rejects(()=>W(51,a),/لرئيس التمريض/);await assert.rejects(()=>W(55,'delete'),/غير معروف/);await assert.rejects(()=>W(55,null),/غير معروف/);
await q("insert into public.admin_extra_roles(admin_id,role) values($1,'head_nursing')",[id(52)]);assert.equal((await W(52,'list')).can_review,true,'the extra role is enough');await q("delete from public.admin_extra_roles where admin_id=$1",[id(52)]);
await q('update public.admins set active=false where id=$1',[id(51)]);await assert.rejects(()=>W(51,'context'),/للتمريض فقط/,'a stopped account');await q('update public.admins set active=true where id=$1',[id(51)]);

// ---------- the stores
const ST='552cff60-fcad-4f4f-9e0e-5c7df1c3b6b7',NS='0a000000-0000-4000-8000-000000000001',CENTRAL='00000000-0000-4000-8000-000000000001';
const names=async n=>(await W(n,'context')).stores.map(s=>s.id);
const dental=await names(51),general=await names(52),all=await names(55);
assert(dental.includes(ST)&&!dental.includes(NS),'dental: her section only');assert(general.includes(NS),'general');assert(all.includes(ST)&&all.includes(NS),'the head nurse: every nursing store');assert(!all.includes(CENTRAL),'not the central store: nursing does not use it today');
await q("insert into public.inventory_location_staff values($1,$2,'receiver')",[NS,id(51)]);assert((await names(51)).includes(NS),'a store she is assigned to');await q('delete from public.inventory_location_staff where admin_id=$1',[id(51)]);
await q("select set_config('t.branch','{0c000000-0000-4000-8000-000000000001}',false)");assert.deepEqual((await names(55)).filter(x=>x===ST||x===NS),[],'another branch');await q("select set_config('t.branch','',false)");

// ---------- an item with two batches and one without
const today=(await q("select (now() at time zone 'Africa/Cairo')::date::text d"))[0].d,day=n=>new Date(Date.parse(today)+n*864e5).toISOString().slice(0,10);
const item=async(n,m)=>(await q("insert into public.inventory_items(name,category,base_unit,markup_percent,created_by) values($1,'عام','قطعة',$2,$3) returning id",[n,m||0,id(1)]))[0].id;
const lot=async(i,no,e,c)=>(await q("insert into public.inventory_lots(item_id,lot_number,expiry_date,received_quantity,unit_cost,created_by) values($1,$2,$3,100,$4,$5) returning id",[i,no,e,c,id(1)]))[0].id;
const put=(i,st,l,qty,c)=>q("insert into public.inventory_movements(item_id,location_id,lot_id,movement_type,quantity_delta,unit_cost,reference_type,created_by) values($1,$2,$3,'opening_balance',$4,$5,'import',$6)",[i,st,l,qty,c,id(1)]);
const bal=async(i,st,l)=>Number((await q('select public.inventory_location_balance($1,$2,$3,$4) n',[st,i,l||null,!l]))[0].n);
const gz=await item('شاش تجربة',20),old=await lot(gz,'OLD',day(-2),3),near=await lot(gz,'NEAR',day(30),4),bare=await item('قطن تجربة');
await put(gz,ST,old,2,3);await put(gz,ST,near,5,4);await put(gz,NS,near,50,4);await put(bare,ST,null,8,1.25);
let c=await W(51,'context');const shelf=n=>c.stores.find(s=>s.id===ST).items.find(x=>x.name===n);
assert.deepEqual([shelf('شاش تجربة').quantity,shelf('شاش تجربة').lots.map(l=>[l.lot,l.quantity,l.expired])],[7,[['OLD',2,true],['NEAR',5,false]]]);assert.deepEqual(shelf('قطن تجربة').lots,[]);assert.deepEqual(c.mine,[]);

// ---------- save: what is refused
const base={store:ST,item:gz,quantity:3,reason:'broken',note:'العلبة وقعت'},P_=x=>({token:tok(),...base,...x});
for(const [x,re] of [[{quantity:0},/أكبر من صفر/],[{quantity:-1},/أكبر من صفر/],[{quantity:'NaN'},/أكبر من صفر/],[{quantity:1.2345},/أكبر من صفر/],[{quantity:'x'},/مراجعة الصنف/],[{quantity:null},/أكبر من صفر/],[{quantity:8},/لا يكفي/],[{reason:'theft'},/اختيار السبب/],[{reason:null},/اختيار السبب/],
 [{reason:'other',note:' '},/كتابة السبب/],[{note:'x'.repeat(251)},/250/],[{store:NS},/من مخازن قسمك/],[{store:CENTRAL},/من مخازن قسمك/],[{store:null},/اختيار المخزن/],[{token:null},/اختيار المخزن/],[{item:bare,lot:near},/لا تخص الصنف/],[{lot:near,quantity:6},/لا يكفي/],[{item:uuid0},/./]])
 await assert.rejects(()=>W(51,'save',P_(x)),re,JSON.stringify(x));
assert.equal(await bal(gz,ST),7);assert.equal((await q('select count(*)::int n from clinic_reception.nurse_waste_entries'))[0].n,0,'a refused one leaves nothing');

// ---------- save: the same rows and the same ledger as the keeper's window. Two identical items, one each.
const cols='movement_type,quantity_delta::text,unit_cost::text,unit_sale_price::text,margin_percent::text,profit_amount::text,patient_invoice_ref,payment_method,note,(lot_id is null) nolot';
const rows=(i,t)=>q('select '+cols+' from public.inventory_movements where item_id=$1 and movement_type=any($2) order by quantity_delta,unit_cost',[i,t]);
const books=(i,t)=>q("select e.source,e.description,e.shift_id,l.account,l.debit::text,l.credit::text from public.inventory_movements m join clinic_finance.entries e on e.source_id=m.id join clinic_finance.lines l on l.entry_id=e.id where m.item_id=$1 and m.movement_type=any($2) order by l.account,l.debit,l.credit",[i,t]);
const twin=async n=>{const i=await item(n,20);await put(i,ST,await lot(i,'A',day(-2),3.33),2,3.33);await put(i,ST,await lot(i,'B',day(30),4),5,4);return i;},i1=await twin('توأم 1'),i2=await twin('توأم 2');
for(const [k,reason] of [['waste','broken'],['expired','expired']]){
 const e=await W(51,'save',P_({item:i1,quantity:1.5+(k==='expired'?1:0),reason,note:'كلام'}));await as(1);
 await call('inventory_consume_at',[ST,i2,1.5+(k==='expired'?1:0),k,e.reason,'','',null]);
 assert.deepEqual(await rows(i1,[k]),await rows(i2,[k]),k+': the same movements');const b=await books(i1,[k]);assert.deepEqual(b,await books(i2,[k]),k+': the same ledger');
 assert(b.length>=2&&b.every(x=>x.source==='inventory_waste'&&['5217','1131'].includes(x.account)));}
assert.equal((await rows(i1,['expired'])).length,2,'taken from two batches, the nearest first');
// at once, with a chosen batch, by the nurse's name; twice with one token
const t1=P_({lot:near}),s1=await W(51,'save',t1);assert.deepEqual([s1.status,s1.quantity,s1.lot,s1.reason,s1.who],['new',3,'NEAR','تمزق أو كسر — العلبة وقعت','ممرضة أسنان تجربة']);assert.deepEqual([await bal(gz,ST),await bal(gz,ST,near),await bal(gz,ST,old),await bal(gz,NS)],[4,2,2,50]);
assert.equal((await W(51,'save',t1)).id,s1.id);assert.equal(await bal(gz,ST),4,'once');await assert.rejects(()=>W(51,'save',{...t1,quantity:1}),/ببيانات مختلفة/);
const s2=await W(52,'save',{...t1,store:NS,lot:null});assert.notEqual(s2.id,s1.id,'the token belongs to the person');
await assert.rejects(()=>W(51,'save',P_({quantity:4.001})),/لا يكفي/,'never below zero');const s3=await W(51,'save',P_({quantity:4,reason:'expired',note:''}));assert.equal(await bal(gz,ST),0,'to zero');assert.equal(s3.reason,'انتهاء الصلاحية');assert(!(await W(51,'context')).stores.find(s=>s.id===ST).items.some(x=>x.name==='شاش تجربة'),'an empty shelf is not offered');
assert.deepEqual((await W(51,'context')).mine.map(x=>x.id).slice(0,2),[s3.id,s1.id],'her own, the last first');assert(!(await W(51,'context')).mine.some(x=>x.id===s2.id));
// the head nurse's screen shows them with the reason, as it shows the keeper's
{await as(55);const w=await call('nursing_stores',['waste',{}]);await as(1);const l=await W(55,'list'),r=w.rows.find(x=>x.at===l.rows.find(z=>z.id===s1.id).at);assert.deepEqual([r.item,r.store,r.reason,r.quantity],['شاش تجربة','رئيسي أسنان','تمزق أو كسر — العلبة وقعت',3],'one screen, matched by the moment');}

// ---------- the review
let l=await W(55,'list');assert.equal(l.waiting.length,5);assert.equal(l.rows.length,5);await q("update clinic_reception.nurse_waste_entries set created_at=now()-interval '40 days' where id=$1",[s2.id]);l=await W(55,'list');assert.deepEqual([l.waiting.length,l.rows.length],[5,4],'an old one still waits');
await assert.rejects(()=>W(55,'list',{from:day(-93),to:today}),/3 شهور/);await assert.rejects(()=>W(55,'list',{from:'x'}),/مراجعة التاريخ/);
await q("select set_config('t.branch','{0c000000-0000-4000-8000-000000000001}',false)");assert.equal((await W(55,'list')).waiting.length,0);await assert.rejects(()=>W(55,'seen',{id:s1.id}),/غير موجود في فرعك/);await assert.rejects(()=>W(55,'wrong',{id:s1.id,reason:'سبب'}),/غير موجود في فرعك/);await q("select set_config('t.branch','',false)");
await assert.rejects(()=>W(55,'seen',{id:uuid0}),/غير موجود/);await assert.rejects(()=>W(55,'seen',{id:'x'}),/غير موجود/);await assert.rejects(()=>W(55,'seen'),/غير موجود/);
const n0=(await q('select count(*)::int n from public.inventory_movements'))[0].n;let r=await W(55,'seen',{id:s2.id});assert.equal(r.status,'seen');assert.equal((await W(55,'seen',{id:s2.id})).reviewed_at,r.reviewed_at,'twice is once');assert.equal((await q('select count(*)::int n from public.inventory_movements'))[0].n,n0,'seen moves nothing');
for(const [x,re] of [[{},/كتابة السبب/],[{reason:' x '},/كتابة السبب/],[{reason:'العبوة سليمة',quantity:3.001},/أكبر من الكمية المسجلة/],[{reason:'العبوة سليمة',quantity:0},/أكبر من صفر/],[{reason:'العبوة سليمة',quantity:-1},/أكبر من صفر/],[{reason:'العبوة سليمة',quantity:'NaN'},/أكبر من صفر/]])await assert.rejects(()=>W(55,'wrong',{id:s1.id,...x}),re,JSON.stringify(x));
r=await W(55,'wrong',{id:s1.id,reason:'العبوة سليمة'});assert.deepEqual([r.status,r.returned,r.review_note],['wrong',3,'العبوة سليمة']);assert.deepEqual([await bal(gz,ST),await bal(gz,ST,near)],[3,3],'back to the same batch');
await W(55,'wrong',{id:s1.id,reason:'العبوة سليمة'});assert.equal(await bal(gz,ST),3,'once');await assert.rejects(()=>W(55,'seen',{id:s1.id}),/غير صحيح/);
const link=(e,t)=>q("select m.movement_type,m.quantity_delta::float8 q,m.note from public.inventory_movements m where m.reference_id=$1 and m.reference_type=$2 order by 2",[e,t]);
assert.deepEqual(await link(s1.id,'nurse_waste'),[{movement_type:'waste',q:-3,note:'تمزق أو كسر — العلبة وقعت'}],'the first movement stays');assert.deepEqual(await link(s1.id,'nurse_waste_return'),[{movement_type:'return',q:3,note:'إلغاء هالك غير صحيح: العبوة سليمة'}]);
const led=async(e,t)=>(await q("select e.source,l.account,(l.debit-l.credit)::float8 v from public.inventory_movements m join clinic_finance.entries e on e.source_id=m.id join clinic_finance.lines l on l.entry_id=e.id where m.reference_id=$1 and m.reference_type=$2 order by v desc",[e,t])).map(x=>[x.source,x.account,x.v]);
assert.deepEqual(await led(s1.id,'nurse_waste'),[['inventory_waste','5217',12],['inventory_waste','1131',-12]]);assert.deepEqual(await led(s1.id,'nurse_waste_return'),[['inventory_waste_return','1131',12],['inventory_waste_return','5217',-12]],'the waste entry itself is reversed (financial manager, 2026-12-30)');
// what came back is not a use and not a hand-back in «حركة المخازن» and «استهلاكي اليوم وأمس» (20261229840000); the entry stays there as waste for the one who recorded it
{await as(55);const mv=await call('nursing_stores',['moves',{}]),mu=await call('nursing_my_use',[]);assert(!mv.moves.some(x=>x.kind==='back'));assert.deepEqual([mu.days[0].items,mu.days[0].moves],[[],[]],'the reviewer used nothing');
 await as(51);const mine_=await call('nursing_my_use',[]);assert.equal(mine_.days[0].items.find(x=>x.item==='شاش تجربة').wasted,7);await as(1);}
// a part of an entry taken from two batches; then after «تمت المراجعة»
r=await W(55,'seen',{id:s3.id});r=await W(55,'wrong',{id:s3.id,reason:'منهم 3 سليمة',quantity:3});assert.deepEqual([r.returned,await bal(gz,ST),(await link(s3.id,'nurse_waste_return')).reduce((t,x)=>t+x.q,0)],[3,6,3]);
for(const x of (await q("select m.lot_id,sum(m.quantity_delta)::float8 n from public.inventory_movements m where m.reference_id=$1 group by 1",[s3.id])))assert(x.n<=0,'no batch gets back more than it gave');
assert.equal((await W(51,'context')).mine.find(x=>x.id===s1.id).review_note,'العبوة سليمة','the nurse sees the answer');

// ---------- «غير صحيح» reverses the waste entry itself, batch by batch; the older way stays behind the same one function
{const N='clinic_reception.nurse_waste_clean_reversal()',set=v=>db.exec("reset role;create or replace function "+N+" returns boolean language sql immutable set search_path = pg_catalog as 'select "+v+"'");
assert.equal((await q('select '+N+' v'))[0].v,true,'decided');
const i3=await twin('توأم 3'),x=await W(51,'save',P_({item:i3,quantity:5,reason:'expired'})),b0=await led(x.id,'nurse_waste');assert.equal(b0.length,4,'two batches, two entries');
const net=async()=>Object.fromEntries((await q("select l.account,sum(l.debit-l.credit)::float8 v from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id join public.inventory_movements m on m.id=e.source_id where m.reference_id=$1 group by 1",[x.id])).map(r=>[r.account,r.v]));
await W(55,'wrong',{id:x.id,reason:'العبوات سليمة'});await W(55,'wrong',{id:x.id,reason:'العبوات سليمة'});assert.deepEqual(await net(),{5217:0,1131:0},'both accounts are back to zero, to the piaster');
const b1=await led(x.id,'nurse_waste_return');assert(b1.every(r=>r[0]==='inventory_waste_return')&&b1.length===4&&!b1.some(r=>r[1]==='4117'),'no 4117 and no count entry');assert((await link(x.id,'nurse_waste_return')).every(m=>m.movement_type==='return'));assert.equal(await bal(i3,ST),7);
const nos=await q("select e.description d,(select w.event_no from clinic_finance.entries w join public.inventory_movements o on o.id=w.source_id where o.reference_id=$1 and o.reference_type='nurse_waste' and o.lot_id=m.lot_id) n from clinic_finance.entries e join public.inventory_movements m on m.id=e.source_id where m.reference_id=$1 and m.reference_type='nurse_waste_return'",[x.id]);assert(nos.length===2&&nos.every(r=>r.n&&r.d.includes('رقم '+r.n+' ')),'each names the entry it reverses');
const y=await W(51,'save',P_({item:i3,quantity:4}));await W(55,'wrong',{id:y.id,reason:'جزء سليم',quantity:1});assert.deepEqual((await led(y.id,'nurse_waste_return')).map(r=>[r[1],r[2]]),[['1131',4],['5217',-4]],'a part goes back to the batch taken last');
const free=await item('مجاني تجربة');await put(free,ST,null,5,0);const z=await W(51,'save',P_({item:free,quantity:1}));await W(55,'wrong',{id:z.id,reason:'العبوة سليمة'});assert.deepEqual([await bal(free,ST),(await led(z.id,'nurse_waste_return')).length],[5,0],'no cost, no entry');
await set('false');const o=await W(51,'save',P_({item:i3,quantity:1}));await W(55,'wrong',{id:o.id,reason:'العبوة سليمة'});assert.deepEqual((await led(o.id,'nurse_waste_return')).map(r=>[r[0],r[1]]),[['inventory_count','1131'],['inventory_count','4117']]);await set('true');await as(1);}

// ---------- two branches: each sees and writes only its own stores, and the entries belong to the branch of the store
{const A=(await q('select branch_id b from public.inventory_locations where id=$1',[NS]))[0].b,B=(await q("insert into public.inventory_branches(name) values('فرع تجربة 2') returning id"))[0].id,at=b=>q("select set_config('t.branch',$1,false)",[b?'{'+b+'}':'']);
const SB=(await q("insert into public.inventory_locations(name,kind,active,branch_id) values('مخزن الفرع الثاني','substore',true,$1) returning id",[B]))[0].id;
for(const l of [SB,CENTRAL])await q("insert into public.inventory_location_staff values($1,$2,'receiver')",[l,id(51)]);
const ib=await item('صنف الفرع الثاني',0);await put(ib,SB,null,6,2);await put(ib,CENTRAL,null,6,2);await put(ib,ST,null,6,2);
await at(A);assert(!(await names(51)).some(x=>x===SB||x===CENTRAL),'neither the other branch nor the central store');for(const st of [SB,CENTRAL])await assert.rejects(()=>W(51,'save',P_({store:st,item:ib,quantity:1})),/من مخازن قسمك/);const ea=await W(51,'save',P_({store:ST,item:ib,quantity:1}));
await at(B);assert.deepEqual(await names(51),[SB],'in the second branch: its store only');assert.deepEqual((await W(51,'context')).mine,[],'and not what she recorded in the first');await assert.rejects(()=>W(51,'save',P_({store:ST,item:ib,quantity:1})),/من مخازن قسمك/);const eb=await W(51,'save',P_({store:SB,item:ib,quantity:2}));
assert.deepEqual((await W(55,'list')).rows.map(x=>x.id),[eb.id]);await assert.rejects(()=>W(55,'wrong',{id:ea.id,reason:'سبب'}),/غير موجود في فرعك/);
await at(A);const la=await W(55,'list');assert(la.rows.some(x=>x.id===ea.id)&&!la.rows.some(x=>x.id===eb.id));for(const a of ['seen','wrong'])await assert.rejects(()=>W(55,a,{id:eb.id,reason:'سبب'}),/غير موجود في فرعك/);
await at('');await q("select set_config('t.branch','{'||$1||','||$2||'}',false)",[A,B]);assert(!(await names(51)).includes(SB),'somebody of both branches records in one at a time');await W(55,'wrong',{id:eb.id,reason:'العبوة سليمة'});await at('');
assert.deepEqual((await q("select distinct e.branch_id b from clinic_finance.entries e join public.inventory_movements m on m.id=e.source_id where m.reference_id=$1",[eb.id])).map(x=>x.b),[B],'both entries are in the branch of the store');
assert.equal((await q("select coalesce(current_setting('clinic_finance.entry_branch',true),'') v"))[0].v,'');await q('delete from public.inventory_location_staff where admin_id=$1',[id(51)]);}

// ---------- a closed day, no money, closed doors
await q("insert into clinic_finance.periods(closed_through,created_by) select $1,$2 where exists(select 1)",[today,id(1)]).then(async()=>{await assert.rejects(()=>W(51,'save',P_({quantity:1})),/مقفلة/);await assert.rejects(()=>W(55,'wrong',{id:s2.id,reason:'سبب'}),/مقفلة/);await q('delete from clinic_finance.periods where closed_through=$1',[today]);});
const keys=new Set();(function walk(o){if(Array.isArray(o))o.forEach(walk);else if(o&&typeof o==='object')for(const k in o){keys.add(k);walk(o[k]);}})([await W(51,'context'),await W(55,'list'),r]);
assert.deepEqual([...keys].sort(),['at','can_review','expired','expiry','id','item','items','lot','lots','mine','name','quantity','reason','returned','review_note','reviewed_at','reviewer','rows','status','store','stores','today','unit','waiting','who'],'exactly these keys, none of them money');
{const g=(await q("select has_function_privilege('anon','public.nurse_waste(text,jsonb)','execute') a, has_function_privilege('authenticated','public.nurse_waste(text,jsonb)','execute') b, has_function_privilege('authenticated','clinic_reception.nurse_waste_stores()','execute') c, has_table_privilege('authenticated','clinic_reception.nurse_waste_entries','select') d, (select relrowsecurity from pg_class where oid='clinic_reception.nurse_waste_entries'::regclass) e"))[0];assert.deepEqual(g,{a:false,b:true,c:false,d:false,e:true});}
assert.equal((await q("select count(*)::int n from pg_proc where proname like 'nurse_waste%' and proconfig is null"))[0].n,0,'search_path is pinned');

// ---------- the way back, and the live dry-run file itself
await assert.rejects(()=>db.exec('reset role;'+down),/هالك مسجل/);await db.exec('rollback;reset role;delete from clinic_reception.nurse_waste_entries;'+down);await as(1);assert.deepEqual(await snap_(),before,'the rollback restores every function and grant');
await db.exec(\`reset role;alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists email text;create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 alter table public.admins add constraint admins_user_id_fkey foreign key (user_id) references auth.users(id) on delete cascade;
 create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active $f$;\`);
// the branch functions as the server has them, and a default branch
{const fn=(f,n)=>{const t=R('supabase/migrations/'+f),m=t.match(new RegExp('create (or replace )?function '+n.replace('.','\\\\.')+'\\\\([\\\\s\\\\S]*?as (\\\\$[a-z]*\\\\$)[\\\\s\\\\S]*?\\\\2;','i'));assert(m,n);return m[0].replace(/^create function/i,'create or replace function')+'\\n';};
 await db.exec("create table if not exists public.branch_settings(branch_id uuid primary key,kind text not null default 'branch',license_label text not null default '',doc_prefix text,is_default boolean not null default false,sort integer not null default 50);create table if not exists public.admin_branches(admin_id uuid not null,branch_id uuid not null,primary key(admin_id,branch_id));create table if not exists public.admin_active_branch(admin_id uuid primary key,branch_id uuid);insert into public.branch_settings(branch_id,is_default) select branch_id,true from public.inventory_locations where id='"+NS+"' on conflict do nothing;");
 if(!(await db.query("select to_regclass('clinic_finance.branch_list') t")).rows[0].t)await db.exec("create view clinic_finance.branch_list as select b.id,b.name name_ar,b.active,s.is_default,s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id=b.id");
 await db.exec(fn('20261204230000_branches_foundation.sql','public.default_branch_id')+fn('20261210120000_branch_visibility.sql','public.sees_all_branches')+['public.my_branch_ids','public.active_branch_id','public.branch_read_ids'].map(n=>fn('20261224070000_branch_check_speed.sql',n)).join('')+fn('20261204230000_branches_foundation.sql','public.write_branch_id'));}
{const out=(await db.exec(live_)).flatMap(r=>r.rows||[]).filter(r=>r.result);if(process.env.SHOW)console.table(out);assert(out.length>=20);assert.deepEqual(out.filter(r=>r.result!=='PASS'),[],'every row of the live dry-run passes here');}
assert.equal((await db.query("select count(*)::int n from public.inventory_items where name like '%rollback%'")).rows[0].n,0,'the live dry-run leaves nothing');
await db.close();console.log('PASS nurse waste: roles, stores, at once, same rows and ledger as the keeper, batches, never below zero, one token once, seen, wrong once and never more, no money keys, closed day, rollback');
}`;
const fnHead = SRC.slice(SRC.indexOf('async function bodyFn(){'), SRC.indexOf(MARK)), src = fnHead + scenario;
const body = '{' + src.slice(src.indexOf('{') + 1, src.lastIndexOf('}')) + '}})().catch(e=>{console.error(e);process.exit(1);});';
const da = fs.readFileSync(path.join(__dirname, 'doctor-assistant-nursing-sql.cjs'), 'utf8'), runner = da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g, 'nurse-waste-entry-run-');
const setupSrc = SRC.slice(0, SRC.indexOf('/* eslint-disable no-undef */'));
const setup = new Function('require', '__dirname', 'fs', 'path', 'assert', setupSrc.replace("const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');", '') + ';return setup;')(require, __dirname, fs, path, assert);
const file = path.join(require('os').tmpdir(), 'nurse-waste-entry-' + process.pid + '.cjs');
fs.writeFileSync(file, setup.replace(/__dirname/g, JSON.stringify(__dirname)) + 'const body=' + JSON.stringify(body) + ';\n' + runner);
try { require(file); } finally { setTimeout(() => { try { fs.unlinkSync(file); } catch (_) { /* gone already */ } }, 0); }
