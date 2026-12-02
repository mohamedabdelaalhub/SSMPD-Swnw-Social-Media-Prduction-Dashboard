// ci:fast
// «اشترينا من برا» (20261202130000) — PGlite, reception bridge boot + the REAL treasury guards (cash_line_guard, post register
// direction) + supplies at service (20261125200000). Live workspace, reception member with execute:
//   drawer path posts Dr 1131 / Cr the register cash on the caller's own shift and the drawer cash drops; the stock is received with
//   a lot and then consumed by «تنفيذ» (billed at the item's sale price); token replay; supplier path → «صيدليات خارجية» payable;
//   employee path → 2135; new item → temporary item (pending_review, billable); > 500 → needs_approval; narrow cash-out exception;
//   receipt / store gate / over-cash refusals; review rights (creator refused), fix_item, report, set_limit; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIG='supabase/migrations/20261202130000_pharmacy_purchase.sql',RB='supabase/rollbacks/20261202130000_pharmacy_purchase.rollback.sql';
(async()=>{const {db,as,call,fin,owner,key,id}=await boot();
 for(const p of ['20261017212113_clinic_ledger_chart_actions.sql','20261018205000_accountant_chart_treasury.sql','20261019001000_treasury_shift_handover.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+p,'utf8'));
 await db.exec(`create schema if not exists storage;create table if not exists storage.objects(id uuid default gen_random_uuid(),bucket_id text,name text);
  do $$begin if to_regprocedure('auth.uid()') is null then create function auth.uid() returns uuid language sql stable as $f$select nullif(current_setting('test.admin',true),'')::uuid$f$; end if;end $$;`);
 if(!(await db.query(`select 1 from pg_attribute where attrelid='public.inventory_items'::regclass and attname='pricing_kind'`)).rows.length)await db.exec(`alter table public.inventory_items add column pricing_kind text default 'supply'`);
 await db.exec(fs.readFileSync('supabase/migrations/20261125200000_supplies_billable_at_service.sql','utf8'));
 await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const one=async(sql,a)=>{const r=await owner(sql,a);return r[0];};
 // ---- live workspace (as reception-bridge.cjs)
 await as(1);await call('clinic_reception_bootstrap');
 const actualItem=await call('inventory_save_item',[null,'RXPH','صنف موجود','مستلزمات','عبوة',1,0,50,3]);const central='00000000-0000-4000-8000-000000000001';
 const actualPatient=(await owner("insert into patients(patient_code,full_name,phone) values('PH-TEST','مريض اختبار','01000000009') returning id"))[0].id;
 await owner('update clinic_reception.settings set live_enabled=true,cutover_at=now()');
 const live=(await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('تشغيل داخل الاختبار فقط','live',$1) returning id",[id(1)]))[0].id;
 await owner("update admins set role='general_manager' where id=$1",[id(3)]);await owner("insert into admins(id,name,role) values($1,'مدير مالي','financial_manager')",[id(6)]);await owner("insert into admin_module_permissions values($1,'accounting',true,true,true)",[id(6)]);await as(1);
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[live,a,p,k]),snap=()=>call('clinic_reception_snapshot',[live,date,date]);
 await cmd('member',{admin_id:id(3),capabilities:['manage','view','review','collect','warehouse','execute','book']});await cmd('member',{admin_id:id(4),capabilities:['view','book','execute','collect']});
 const pat=(await cmd('patient_attach',{patient_id:actualPatient})).id;
 const item=(await cmd('item',{code:'REALPH',name:'صنف موجود',unit:'عبوة',markup:50})).id,loc=(await cmd('location',{name:'المركزي'})).id,loc2=(await cmd('location',{name:'مخزن تاني'})).id;
 await cmd('master_link',{kind:'item',id:item,external_id:actualItem});await cmd('master_link',{kind:'location',id:loc,external_id:central});
 await owner('update public.inventory_items set patient_billable=true where id=$1',[actualItem]);await as(1);
 const provider=(await cmd('provider',{name:'طبيب اختبار',department:'جلدية',branch:'حدائق الأهرام'})).id;await cmd('master_link',{kind:'provider',id:provider,doctor_key:'PH-DOCTOR'});
 await cmd('service',{code:'DERMPH',name:'جلسة اختبار',department:'جلدية',price:100,minutes:30,bom:[]});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'DERMPH',rate:0,from:date,to:'2030-01-01',reference:'PHAG'})).id;await as(3);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 const service=(await snap()).services.find(x=>x.code==='DERMPH').id;
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00Z',ends_at:date+'T21:00Z'});
 let hour=4;async function order(){await as(1);const a=(await cmd('book',{patient_id:pat,provider_id:provider,service_id:service,starts_at:date+'T'+String(++hour).padStart(2,'0')+':00Z'})).id;const v=(await cmd('arrive',{id:a})).id;return (await snap()).orders.find(x=>x.visit_id===v).id;}
 const o1=await order(),o2=await order(),o3=await order();
 // ---- treasury: a main register + the reception collection register, Mazen's open shift with 300 collected
 for(const code of ['0191','0192'])await fin('ledger_command',['account_create',{code,name:'حساب خزينة '+code,kind:'asset',is_postable:true},key()]);
 const run=(a,p)=>fin('treasury_command',[a,p,key()]);
 const main=await run('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:'0191',assigned_to:id(3),limit:1000});
 const rcp=await run('register_save',{name:'خزينة الاستقبال',treasury_kind:'collection',account_code:'0192',assigned_to:id(4),parent_register_id:main.id});
 const shift=(await one("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,gen_random_uuid(),0) returning id",[rcp.id,id(4)])).id;
 await as(4);await owner("select clinic_finance.post('collection',gen_random_uuid(),'تحصيل اختبار',$1,'1111','4116',300)",[shift]);
 const cash=async()=>{const v=+(await one('select clinic_finance.shift_cash($1) n',[shift])).n;return v;};assert.equal(await cash(),300,'300 in the drawer');
 const receipt=async(n,u=4)=>{const path=id(u)+'/'+n+'.jpg';await owner("insert into storage.objects(bucket_id,name) values('shift-expense-receipts',$1)",[path]);return path;};
 const r1=await receipt('r1'),r2=await receipt('r2'),r3=await receipt('r3'),r4=await receipt('r4'),r5=await receipt('r5');
 const buy=async(n,p,k=key())=>{await as(n);return call('clinic_reception_pharmacy_buy',[live,p,k]);};
 const review=async(n,a,p={})=>{await as(n);return call('clinic_reception_pharmacy_review',[live,a,p]);};
 const stock=async(it,l=central)=>{const v=+(await one('select public.inventory_location_balance($1,$2,null,true) n',[l,it])).n;return v;};
 const lines=async(pid)=>owner("select l.account,l.debit::float d,l.credit::float c,e.shift_id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='pharmacy_purchase' and e.source_id=$1 order by l.debit desc",[pid]);

 // ---- refusals before anything moves
 const base={order_id:o1,location_id:loc,item_id:item,quantity:2,unit_cost:10,pharmacy:'صيدلية الشفاء',paid_from:'drawer',receipt_path:r1};
 await assert.rejects(()=>buy(4,{...base,receipt_path:''}),/صوّر فاتورة الصيدلية/);
 await assert.rejects(()=>buy(4,{...base,receipt_path:id(2)+'/x.jpg'}),/صوّر فاتورة الصيدلية/,'someone else path');
 await assert.rejects(()=>buy(4,{...base,quantity:0}),/الكمية/);
 await assert.rejects(()=>buy(4,{...base,unit_cost:''}),/سعر الشراء|راجع/);
 await assert.rejects(()=>buy(4,{...base,pharmacy:'x'}),/اسم الصيدلية/);
 await assert.rejects(()=>buy(4,{...base,paid_from:'bank'}),/اتدفع منين/);
 await assert.rejects(()=>buy(4,{...base,location_id:loc2}),/مش مربوط/);
 await owner("insert into clinic_reception.consume_locations(workspace_id,section,location_id) values($1,'general',$2)",[live,loc2]);
 await assert.rejects(()=>buy(4,{...base}),/مخزن القسم/,'store gate');
 await owner('delete from clinic_reception.consume_locations where workspace_id=$1',[live]);
 await assert.rejects(()=>buy(4,{...base,quantity:40}),e=>/أقل من المبلغ/.test(e.message),'over the drawer cash');
 await assert.rejects(()=>buy(5,base),/./,'no execute rights');
 // a direct post() of a cash-out with source pharmacy_purchase but no purchase row is still refused (narrow door)
 await as(4);await assert.rejects(()=>owner("select clinic_finance.post('pharmacy_purchase',gen_random_uuid(),'x',$1,'1131','1111',5)",[shift]),/للاستلام|الصرف|الخزينة/);
 assert.equal(await cash(),300,'nothing left the drawer');

 // ---- 1) drawer path, existing item
 const s0=await stock(actualItem),tok1=key();
 const a1=await buy(4,base,tok1);
 assert.equal(a1.status,'posted');assert.equal(a1.item_id,item);assert.equal(a1.location_id,loc);assert.equal(+a1.total,20);assert.equal(a1.new_item,false);
 assert.equal(await cash(),280,'drawer cash dropped by 20');
 let L=await lines(a1.purchase_id);assert.deepEqual(L.map(x=>[x.account,x.d,x.c]),[['1131',20,0],['0192',0,20]],'Dr 1131 / Cr the register cash account');assert.equal(L[0].shift_id,shift,'on the caller shift');
 assert.equal(await stock(actualItem),s0+2,'received into the store');
 const lot=await one("select l.unit_cost::float c,l.received_quantity::float q,l.supplier_name s,m.reference_type rt from inventory_lots l join inventory_movements m on m.lot_id=l.id where m.reference_id=$1",[a1.purchase_id]);
 assert.deepEqual([lot.c,lot.q,lot.s,lot.rt],[10,2,'صيدلية الشفاء','pharmacy_purchase'],'one lot at the buy price');
 assert.equal(+(await one("select count(*) n from clinic_finance.entries where source='inventory_purchase'")).n,0,'supplier-invoice trigger did not fire');
 const a1b=await buy(4,base,tok1);assert.equal(a1b.purchase_id,a1.purchase_id);assert.equal(a1b.duplicate,true,'token replay');assert.equal(await cash(),280);assert.equal(await stock(actualItem),s0+2);
 // «تنفيذ» consumes it and bills it at the sale price
 const sale1=+a1.sale_price;assert(sale1>0,'sale price');
 await as(4);await cmd('execute',{id:o1,location_id:loc,materials:[{item_id:item,quantity:2}],additional_confirmed:false});
 let s=await snap();assert.equal(+s.invoices.find(x=>x.order_id===o1).amount,100+2*sale1,'billed at sale price');assert.equal(await stock(actualItem),s0,'consumed');

 // ---- 2) supplier path, NEW temporary item
 await assert.rejects(()=>buy(4,{order_id:o2,location_id:loc,item_name:'صنف موجود',unit:'عبوة',quantity:1,unit_cost:7,pharmacy:'صيدلية النور',paid_from:'supplier',receipt_path:r2}),/موجود في المخزن/,'a permanent item must be picked');
 const supId=(await one("select id from inventory_suppliers where name='صيدليات خارجية'")).id,sb0=+(await one('select clinic_finance.supplier_balance($1) n',[supId])).n;
 const a2=await buy(4,{order_id:o2,location_id:loc,item_name:'ستيمولان امبول',unit:'أمبول',quantity:1,unit_cost:7,pharmacy:'صيدلية النور',paid_from:'supplier',receipt_path:r2});
 assert.equal(a2.status,'posted');assert.equal(a2.new_item,true);assert.equal(await cash(),280,'drawer untouched');
 const tmp=await one("select i.id,i.pending_review p,i.patient_billable b,i.base_unit u from inventory_items i join clinic_reception.items r on r.inventory_item_id=i.id where r.id=$1",[a2.item_id]);
 assert.deepEqual([tmp.p,tmp.b,tmp.u],[true,true,'أمبول'],'temporary item flagged + billable');
 assert.equal(+(await one('select clinic_finance.supplier_balance($1) n',[supId])).n,sb0+7,'owed to «صيدليات خارجية»');
 L=await lines(a2.purchase_id);assert.deepEqual(L.map(x=>[x.account,x.d,x.c]),[['1131',7,0],['2111',0,7]]);assert.equal(L[0].shift_id,null);
 await as(4);await cmd('execute',{id:o2,location_id:loc,materials:[{item_id:a2.item_id,quantity:1}],additional_confirmed:false});
 s=await snap();assert.equal(+s.invoices.find(x=>x.order_id===o2).amount,100+ +a2.sale_price,'temp item billed at its sale price');assert(+a2.sale_price>=7);
 // the same temporary item bought again is reused
 const a2b=await buy(4,{order_id:o2,location_id:loc,item_name:'ستيمولان  امبول',unit:'أمبول',quantity:1,unit_cost:7,pharmacy:'صيدلية النور',paid_from:'supplier',receipt_path:r2});
 assert.equal(a2b.item_id,a2.item_id);assert.equal(a2b.new_item,false);

 // ---- 3) employee pocket
 const a3=await buy(4,{order_id:o3,location_id:loc,item_id:item,quantity:1,unit_cost:30,pharmacy:'صيدلية الشفاء',paid_from:'employee',receipt_path:r3});
 L=await lines(a3.purchase_id);assert.deepEqual(L.map(x=>[x.account,x.d,x.c]),[['1131',30,0],['2135',0,30]],'owed to the employee (2135)');assert.equal(a3.status,'posted');
 // ---- 4) > 500 → needs_approval (still recorded); no receipt → needs_approval
 const a4=await buy(4,{order_id:o3,location_id:loc,item_id:item,quantity:60,unit_cost:10,pharmacy:'صيدلية الشفاء',paid_from:'employee',receipt_path:r4});
 assert.equal(a4.status,'needs_approval');assert.equal(+a4.total,600);assert(/500/.test(a4.approval_reason));
 await assert.rejects(()=>buy(4,{order_id:o3,location_id:loc,item_id:item,quantity:1,unit_cost:5,pharmacy:'صيدلية',paid_from:'employee',no_receipt:true,note:'لا'}),/مفيش فاتورة/);
 const a5=await buy(4,{order_id:o3,location_id:loc,item_id:item,quantity:1,unit_cost:5,pharmacy:'صيدلية الحي',paid_from:'employee',no_receipt:true,note:'الصيدلية مبتطلعش فواتير'});
 assert.equal(a5.status,'needs_approval');assert(/فاتورة/.test(a5.approval_reason));
 // GM buys too (to test «not the creator»)
 const a6=await buy(3,{order_id:o3,location_id:loc,item_id:item,quantity:1,unit_cost:4,pharmacy:'صيدلية الحي',paid_from:'employee',receipt_path:await receipt('gm',3)});

 // ---- review
 await assert.rejects(()=>review(4,'list'),/لمسؤول المخزن والحسابات/,'reception cannot review');
 let lst=await review(6,'list');assert.equal(lst.can_cost,true);assert(lst.purchases.length>=6);assert(lst.temp_items.some(x=>x.id===tmp.id));
 assert.equal(+lst.purchases.find(x=>x.id===a4.purchase_id).total,600);
 await assert.rejects(()=>review(3,'approve',{id:a6.purchase_id}),/بنفسك/,'creator refused');
 await review(6,'approve',{id:a6.purchase_id});
 await assert.rejects(()=>review(6,'reject',{id:a5.purchase_id,note:''}),/سبب الرفض/);
 assert.equal((await review(6,'reject',{id:a5.purchase_id,note:'من غير فاتورة'})).status,'rejected');
 assert.equal((await review(3,'approve',{id:a4.purchase_id})).status,'approved');
 await assert.rejects(()=>review(3,'approve',{id:a4.purchase_id}),/اتراجع قبل كده/);
 await assert.rejects(()=>review(6,'fix_item',{item_id:tmp.id,name:'ستيمولان'}),/لمسؤول المخزن/,'finance reviewer cannot fix items');
 await review(3,'fix_item',{item_id:tmp.id,name:'ستيمولان أمبول 2 مل',category:'أدوية',fixed_sale_price:12});
 const fixed=await one("select i.name,i.pending_review p,r.sale_price::float sp,r.name rn from inventory_items i join clinic_reception.items r on r.inventory_item_id=i.id where i.id=$1",[tmp.id]);
 assert.deepEqual([fixed.name,fixed.p,fixed.sp,fixed.rn],['ستيمولان أمبول 2 مل',false,12,'ستيمولان أمبول 2 مل'],'item fixed + reception mirror');
 const rep=await review(6,'report',{month:date.slice(0,7)});
 const rr=rep.rows.find(x=>x.inventory_item_id===actualItem);assert.equal(+rr.times,4,'existing item: 4 purchases (rejected one excluded)');assert.equal(+rr.quantity,64);assert.equal(+rr.total,20+30+600+4);
 assert.equal(+rep.rows.find(x=>x.inventory_item_id===tmp.id).times,2);
 await assert.rejects(()=>review(4,'set_limit',{limit:800}),/المخزن والحسابات/);
 assert.equal(+(await review(6,'set_limit',{limit:800})).limit,800);
 const a7=await buy(4,{order_id:o3,location_id:loc,item_id:item,quantity:70,unit_cost:10,pharmacy:'صيدلية الشفاء',paid_from:'employee',receipt_path:r5});assert.equal(a7.status,'posted','700 under the new 800 limit');
 // grants
 assert.equal((await one("select has_function_privilege('authenticated','public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)','execute') a, has_function_privilege('authenticated','clinic_finance.pharmacy_drawer_ok(uuid,uuid,numeric)','execute') b")).a,true);
 assert.equal((await one("select has_function_privilege('anon','public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)','execute') a")).a,false);

 // ---- the live dry-run file: same body as the migration, and its checks run here (Mazen mapped to the reception member)
 {const mig=fs.readFileSync(MIG,'utf8'),dry=fs.readFileSync('tests/pharmacy-purchase-live-rollback.sql','utf8'),mk='-- >>> body (copied verbatim into tests/pharmacy-purchase-live-rollback.sql) >>>\n';
  const body=mig.slice(mig.indexOf(mk)+mk.length,mig.indexOf('-- <<< end body <<<'));assert(body.length>20000&&dry.includes(body),'dry-run carries the migration body verbatim');
  assert(/^begin;/m.test(dry)&&/\nrollback;\s*$/.test(dry)&&!/\ncommit;/.test(dry),'dry-run is one transaction ending in ROLLBACK');
  {const p2=(await owner("insert into patients(patient_code,full_name,phone) values('PH-DRY','مريض تاني','01000000008') returning id"))[0].id;await as(1);await cmd('patient_attach',{patient_id:p2});}
  const checks=dry.slice(dry.indexOf('create temp table ph_live'),dry.lastIndexOf('select step, expected'));
  await db.exec('reset role');await db.exec(`alter table admins add column if not exists user_id uuid;update admins set user_id='f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' where id='${id(4)}';
   alter table clinic_reception.services add column if not exists placeholder boolean not null default false;alter table clinic_reception.services add column if not exists requires_device boolean not null default false;
   create or replace function auth.uid() returns uuid language sql stable as $f$select coalesce(nullif(current_setting('request.jwt.claim.sub',true),'')::uuid,nullif(current_setting('test.admin',true),'')::uuid)$f$;
   update clinic_finance.shifts set status='open' where id='${shift}';update clinic_reception.pharmacy_settings set approval_limit=500;`);
  await db.query("select set_config('test.admin',$1,false)",[id(4)]);
  await db.exec('begin');
  // the bridge boot has no «walk_in» (a later reception migration): inside this rolled-back block only, walk_in = book at a free slot today
  await db.exec(`alter function public.clinic_reception_command(uuid,text,jsonb,uuid) rename to cmd_dry_inner;alter function public.cmd_dry_inner(uuid,text,jsonb,uuid) set schema clinic_reception;
   create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$begin
    if p_action='walk_in' then return clinic_reception.cmd_dry_inner(p_workspace,'book',jsonb_build_object('patient_id',p_payload->>'patient_id','provider_id',p_payload->>'provider_id','service_id',p_payload->>'service_id','starts_at','${date}T20:00:00Z'),p_token);end if;
    return clinic_reception.cmd_dry_inner(p_workspace,p_action,p_payload,p_token);end $f$;grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
  await db.exec(checks);const rows=(await db.query('select step,expected,actual,ok from ph_live order by n')).rows;await db.exec('rollback');
  await db.exec("select set_config('request.jwt.claim.sub','',false)");
  const bad=rows.filter(r=>!r.ok);if(bad.length)console.log('dry-run rows not ok here:',JSON.stringify(bad,null,1));
  assert(rows.length>=2&&rows[0].ok,'dry-run setup row');
  for(const st of ['P0','P1','P2','P3','P4','P5','P6'])assert(rows.some(r=>r.step.startsWith(st)&&r.ok),'dry-run '+st+' ok in PGlite');}
 // ---- rollback: guards back to before, functions gone, history kept
 const before=(await one("select def from clinic_reception.pharmacy_saved_defs where name='post'")).def,gb=(await one("select def from clinic_reception.pharmacy_saved_defs where name='cash_line_guard'")).def;
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await one("select pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure) d")).d,before,'post() restored');
 assert.equal((await one("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).d,gb,'cash_line_guard restored');
 assert.equal((await one("select to_regprocedure('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)') f")).f,null);
 assert(+(await one('select count(*) n from clinic_reception.pharmacy_purchases_rolled_back')).n>=7,'history kept');
 await db.close();
 console.log('PASS pharmacy purchase: drawer Dr1131/Cr register cash on the caller shift (cash drops), lot at buy price consumed by «تنفيذ» at sale price, token replay, supplier «صيدليات خارجية» payable, employee 2135, temp item flagged+billable+reused, >500 and no-receipt → needs_approval, narrow cash-out door, refusals (receipt / store gate / unlinked store / over cash / rights), review (creator refused, reject reason, fix_item, report, set_limit), grants, live dry-run file (verbatim body, P0–P6 pass here), rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
