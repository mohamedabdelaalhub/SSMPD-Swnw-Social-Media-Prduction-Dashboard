// ci:fast
// «خدمة شاملة / غير شاملة الأدوية والمستلزمات» (owner 2026-12-06; mig 20261206650000). PGlite, reception bridge boot + 20261125200000.
//   default «غير شاملة»: every item with a sale price is billed at it, an item with no sale price stays at cost (never blocks);
//   invoice «— أدوية ومستلزمات: …»; the accounts mark «شاملة» (reception cannot): items at cost except the item flag / per-service
//   exception, invoice «— شاملة الأدوية والمستلزمات: names»; per-order «شاملة» request → المدير المالي approves (maker ≠ checker),
//   billed «غير شاملة» until approved, refused after execution, «إنهاء» does not nag for it; inbox lists it; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIG0='supabase/migrations/20261125200000_supplies_billable_at_service.sql',MIG='supabase/migrations/20261206650000_service_supplies_included.sql',RB='supabase/rollbacks/20261206650000_service_supplies_included.rollback.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 // a stand-in journey command (the real one lives in the journey migrations): «إنهاء الزيارة» → visit_close
 await db.exec(`create function public.clinic_reception_journey_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$
   begin if p_action='visit_complete' then return public.clinic_reception_command(p_workspace,'visit_close',jsonb_build_object('id',p_payload->>'visit_id','reason',p_payload->>'reason'),p_token); end if; raise exception 'x'; end $$;
   grant execute on function public.clinic_reception_journey_command(uuid,text,jsonb,uuid) to authenticated;
   create function public.inventory_pricing_list() returns jsonb language plpgsql stable security definer as $$ begin
     return (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name,
            'pricing_kind', i.pricing_kind, 'sale_price', 0)), '[]') from public.inventory_items i); end $$;`);
 if(!(await db.query(`select 1 from pg_attribute where attrelid='public.inventory_items'::regclass and attname='pricing_kind'`)).rows.length)await db.exec(`alter table public.inventory_items add column pricing_kind text default 'supply'`);
 await db.exec(fs.readFileSync(MIG0,'utf8'));
 // the finance inbox + reviewer + roles the new file wraps / reads (stand-ins; the real ones live in the finance migrations)
 await db.exec(`create schema if not exists clinic_finance;
   do $x$ begin
     if to_regprocedure('clinic_finance.allowed(text)') is null then
       execute $f$create function clinic_finance.allowed(p_action text) returns boolean language sql stable as 'select public.my_admin_id()=''61000000-0000-4000-8000-000000000002'''$f$; end if;
     if to_regprocedure('public.clinic_review_inbox()') is null then
       execute $f$create function public.clinic_review_inbox() returns jsonb language sql stable as 'select jsonb_build_object(''visible'',true,''requests'',''[]''::jsonb,''counts'',jsonb_build_object(''requests'',0,''total'',0))'$f$;
       execute 'grant execute on function public.clinic_review_inbox() to authenticated'; end if; end $x$;
   grant usage on schema clinic_finance to authenticated;
   do $x$ begin if not exists(select 1 from pg_attribute where attrelid='public.admins'::regclass and attname='email') then alter table public.admins add column email text; end if;
     if not exists(select 1 from pg_attribute where attrelid='public.admins'::regclass and attname='name') then alter table public.admins add column name text; end if; end $x$;
`);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await as(1);const w=await call('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),snap=()=>call('clinic_reception_snapshot',[w,date,date]),sup=(a,p)=>call('clinic_reception_visit_supplies',[w,a,p]);
 let s=await snap();const pat=s.patients[0].id,pro=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute']});await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
 const gel=(await cmd('item',{code:'GEL',name:'جل تبريد',unit:'عبوة',markup:0,track_expiry:false})).id,cream=(await cmd('item',{code:'CRM',name:'كريم مهدئ',unit:'أنبوبة',markup:0,track_expiry:false})).id;
 const L1=(await cmd('location',{name:'فرعي مستلزمات تمريض'})).id,L2=(await cmd('location',{name:'فندقة'})).id;
 await db.exec('reset role');
 for(const [it,loc] of [[gel,L1],[cream,L1],[gel,L2],[cream,L2]]){const lot=(await db.query(`insert into clinic_reception.lots(workspace_id,item_id,unit_cost) values($1,$2,10) returning id`,[w,it])).rows[0].id;
  await db.query(`insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,actor_id) values($1,$2,$3,$4,'receipt',100,10,$5)`,[w,it,loc,lot,id(1)]);}
 await db.query(`update clinic_reception.items set sale_price=case when id=$1 then 85 else 20 end where id in ($1,$2)`,[cream,gel]);
 await db.query(`update clinic_reception.items set patient_billable=true where id=$1`,[cream]);   // trial: no inventory link → set directly
 await as(1);
 await cmd('service',{code:'LSR',name:'ليزر نص اليدين',department:dept,price:500,minutes:30,bom:[{item_id:gel,quantity:1,included:true},{item_id:cream,quantity:1,included:true}]});
 s=await snap();const service=s.services.find(x=>x.code==='LSR').id;
 const ag=(await cmd('agreement',{provider_id:pro,service_code:'LSR',rate:0,from:date,to:'2030-01-01',reference:'SUP-AG'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:pro,starts_at:date+'T05:00Z',ends_at:date+'T20:00Z'});
 let hour=5;async function visit(){const a=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:service,starts_at:date+'T'+String(++hour).padStart(2,'0')+':00Z'})).id;const v=(await cmd('arrive',{id:a})).id;return {a,v,o:(await snap()).orders.find(x=>x.visit_id===v).id};}
 const inv=async o=>(await snap()).invoices.find(x=>x.order_id===o);
 const moves=async o=>{await db.exec('reset role');const r=(await db.query(`select i.code,m.kind,sum(-m.quantity)::numeric q from clinic_reception.movements m join clinic_reception.items i on i.id=m.item_id where m.source_id=$1 group by 1,2 order by 1,2`,[o])).rows.map(r=>r.code+':'+r.kind+':'+Number(r.q));await as(1);return r;};

 const tape=(await (async()=>{await as(1);return cmd('item',{code:'TAP',name:'بلاستر',unit:'قطعة',markup:0,track_expiry:false});})()).id;
 await db.exec('reset role');{const lot=(await db.query(`insert into clinic_reception.lots(workspace_id,item_id,unit_cost) values($1,$2,2) returning id`,[w,tape])).rows[0].id;
  await db.query(`insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,actor_id) values($1,$2,$3,$4,'receipt',100,2,$5)`,[w,tape,L1,lot,id(1)]);
  await db.query(`update clinic_reception.items set sale_price=0 where id=$1`,[tape]);}
 await as(1);
 await cmd('service',{code:'HYD',name:'جلسة هيدرافيشال',department:dept,price:600,minutes:30,bom:[{item_id:gel,quantity:1,included:true},{item_id:cream,quantity:1,included:true},{item_id:tape,quantity:1,included:true}]});
 s=await snap();const hyd=s.services.find(x=>x.code==='HYD').id;
 const ag2=(await cmd('agreement',{provider_id:pro,service_code:'HYD',rate:0,from:date,to:'2030-01-01',reference:'SUP-AG2'})).id;await as(2);await cmd('agreement_review',{id:ag2,approve:true});await as(1);
 async function visitS(svc){const a=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc,starts_at:date+'T'+String(++hour).padStart(2,'0')+':00Z',source:'phone'})).id;const v=(await cmd('arrive',{id:a})).id;return {a,v,o:(await snap()).orders.find(x=>x.visit_id===v).id};}
 const SM=(a,p)=>call('clinic_reception_supplies_mode',[w,a,p]);
 // 1) default «غير شاملة»: gel 20 + cream 85 billed, the no-price tape at cost; invoice lists the charged items
 let x1=await visitS(hyd);await cmd('execute',{id:x1.o,location_id:L1});
 let I=await inv(x1.o);assert.equal(Number(I.amount),705,'600 + gel 20 + cream 85');assert.deepEqual(await moves(x1.o),['CRM:sale:1','GEL:sale:1','TAP:included:1']);
 assert.equal(I.description,'جلسة هيدرافيشال — أدوية ومستلزمات: جل تبريد × 1 = 20.00، كريم مهدئ × 1 = 85.00');
 // 2) the accounts mark it «شاملة»; reception cannot
 await as(1);await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']});await cmd('member',{admin_id:id(2),capabilities:['view']});
 await as(4);await assert.rejects(()=>SM('set',{service_id:hyd,included:true}),/للحسابات بس/);
 let L=await SM('services',{q:'هيدرا'});assert.equal(L.can_set,false);assert.equal(L.rows[0].included,false);
 await as(2);assert.equal((await SM('services',{q:'هيدرا'})).can_set,true,'the accountant');
 assert.equal((await SM('set',{service_id:hyd,included:true})).included,true);
 await as(1);let x2=await visitS(hyd);await cmd('execute',{id:x2.o,location_id:L1});
 I=await inv(x2.o);assert.equal(Number(I.amount),685,'600 + cream 85 (the item flag = an exception inside a شاملة service)');assert.deepEqual(await moves(x2.o),['CRM:sale:1','GEL:included:1','TAP:included:1']);
 assert.equal(I.description,'جلسة هيدرافيشال — شاملة الأدوية والمستلزمات: بلاستر، جل تبريد');
 // per-service exception (one or more items): cream included too
 await cmd('item_billing',{service_id:hyd,item_id:cream,billable:false}).catch(async()=>{await db.exec('reset role');await db.query(`insert into clinic_reception.service_billing values($1,$2,$3,false,$4) on conflict (service_id,item_id) do update set billable=false`,[w,hyd,cream,id(1)]);await as(1);});
 let x3=await visitS(hyd);await cmd('execute',{id:x3.o,location_id:L1});assert.equal(Number((await inv(x3.o)).amount),600,'all included');
 await as(2);await SM('set',{service_id:hyd,included:false});await as(1);
 await db.exec('reset role');await db.query(`delete from clinic_reception.service_billing where service_id=$1`,[hyd]);await as(1);
 // 3) per-visit «شاملة» by the patient's price list → المدير المالي
 let x4=await visitS(hyd);
 await as(4);await assert.rejects(()=>SM('request',{order_id:x4.o,reason:'x'}),/٣ حروف/);
 const rq=(await SM('request',{order_id:x4.o,reason:'لايحة عقد شركة تجربة — شاملة'})).id;
 await assert.rejects(()=>SM('request',{order_id:x4.o,reason:'تاني مرة'}),/قبل كده/);
 await assert.rejects(()=>SM('approve',{id:rq}),/للمدير المالي/);
 let O=await SM('order',{order_id:x4.o});assert.equal(O.request.status,'pending');assert.equal(O.service_included,false);
 await as(3);const IB=await call('clinic_review_inbox',[]);const it=IB.requests.find(r=>r.source==='supplies_mode');assert.ok(it&&it.id===rq);assert.equal(it.service,'جلسة هيدرافيشال');
 await assert.rejects(()=>SM('reject',{id:rq}),/سبب الرفض/);
 assert.equal((await SM('approve',{id:rq})).status,'approved');
 await as(1);await cmd('execute',{id:x4.o,location_id:L1});
 I=await inv(x4.o);assert.equal(Number(I.amount),685,'approved شاملة for this order: gel at cost, cream (item flag) billed');assert.match(I.description,/شاملة الأدوية والمستلزمات: بلاستر، جل تبريد$/);
 // another order of the same service stays «غير شاملة»
 let x5=await visitS(hyd);await cmd('execute',{id:x5.o,location_id:L1});assert.equal(Number((await inv(x5.o)).amount),705);
 // 4) pending until approved → billed «غير شاملة»; approving after execution is refused
 let x6=await visitS(hyd);await as(4);const rq2=(await SM('request',{order_id:x6.o,reason:'لايحة نقابة'})).id;await as(1);await cmd('execute',{id:x6.o,location_id:L1});
 assert.equal(Number((await inv(x6.o)).amount),705,'still pending → غير شاملة');
 await as(3);await assert.rejects(()=>SM('approve',{id:rq2}),/اتنفذت خلاص/);assert.equal((await SM('reject',{id:rq2,note:'اتنفذت قبل الموافقة'})).status,'rejected');
 // request after execution refused; cancel by the requester
 await as(4);await assert.rejects(()=>SM('request',{order_id:x6.o,reason:'لايحة'}),/اتنفذت خلاص/);
 let x7=await visitS(hyd);const rq3=(await SM('request',{order_id:x7.o,reason:'لايحة'})).id;assert.equal((await SM('cancel',{id:rq3})).status,'cancelled');
 // «إنهاء» does not nag about «missing» billable supplies on an approved شاملة order
 await as(1);await cmd('visit_close',{id:x4.v});
 // the OPTIONAL backfill (owner's choice): services that give an at-cost priced supply today start «شاملة»; ends in ROLLBACK as shipped
 {await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
  const BF=fs.readFileSync('supabase/backfills/20261206650000_service_supplies_start_included.sql','utf8');assert.match(BF.trim(),/rollback;$/);
  const res=await db.exec(BF);const before=res.find(r=>r.fields.some(f=>f.name==='services_to_mark')).rows[0];
  assert.ok(Number(before.services_to_mark)>=1);assert.match(before.names,/هيدرافيشال/,'the HYD service (gel at cost today) would start شاملة');
  assert.equal((await db.query('select supplies_included i from clinic_reception.services where id=$1',[hyd])).rows[0].i,false,'shipped with ROLLBACK: nothing kept');
  await db.exec(BF.replace(/rollback;\s*$/,'commit;'));assert.equal((await db.query('select supplies_included i from clinic_reception.services where id=$1',[hyd])).rows[0].i,true,'COMMIT keeps it');
  assert.equal((await db.query("select count(*)::int n from clinic_reception.audit where action='supplies_included_set' and detail->>'via'='start_included_backfill'")).rows[0].n>=1,true);
  await db.query('update clinic_reception.services set supplies_included=false');await db.query("update clinic_reception.workspaces set mode='trial' where id=$1",[w]);await as(1);}
 // rollback: back to the item flag + per-service exception only
 const LIVEF=fs.readFileSync('tests/service-supplies-included-live-rollback.sql','utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVEF.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()));assert.match(LIVEF.trim(),/rollback;$/);
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));await as(1);
 let x8=await visitS(hyd);await cmd('execute',{id:x8.o,location_id:L1});assert.equal(Number((await inv(x8.o)).amount),685,'rollback: gel back to included, cream billed by its flag');
 await db.exec('reset role');assert.equal((await db.query(`select count(*)::int n from information_schema.columns where table_name='services' and column_name='supplies_included'`)).rows[0].n,0);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 console.log('PASS service supplies included: default غير شاملة (sale-priced items billed, no-price at cost, invoice lines), accounts mark شاملة (reception refused), item flag + per-service exception, per-visit شاملة → المدير المالي (maker ≠ checker, pending = غير شاملة, refused after execution), inbox, visit close, rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
