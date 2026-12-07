// ci:fast
// «الخدمة الشاملة» من نص قايمة الأسعار (د. دينا, 2026-12-07; mig 20261206670000 on top of 20261206650000).
//   text rule (شامل/شاملة/شاملاً + مستلزم/ادوي/دواء, not «غير شامل», tashkeel incl. «ٌ»); cash → the Sono name; a contract quote →
//   the entity's name in its list (+ aliases); manual flag / approved request only ADD شاملة; execute, invoice, accounts list, order
//   state, request refusal; rollback to the 650000 text. Built on the 20261206650000 test setup.
// (setup copied from tests/service-supplies-included-sql.cjs:) PGlite, reception bridge boot + 20261125200000.
//   default «غير شاملة»: every item with a sale price is billed at it, an item with no sale price stays at cost (never blocks);
//   invoice «— أدوية ومستلزمات: …»; the accounts mark «شاملة» (reception cannot): items at cost except the item flag / per-service
//   exception, invoice «— شاملة الأدوية والمستلزمات: names»; per-order «شاملة» request → المدير المالي approves (maker ≠ checker),
//   billed «غير شاملة» until approved, refused after execution, «إنهاء» does not nag for it; inbox lists it; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIG0='supabase/migrations/20261125200000_supplies_billable_at_service.sql',MIG='supabase/migrations/20261206650000_service_supplies_included.sql',MIG2='supabase/migrations/20261206670000_supplies_included_by_list_text.sql',RB2='supabase/rollbacks/20261206670000_supplies_included_by_list_text.rollback.sql';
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

 await db.exec('reset role');await db.exec(fs.readFileSync(MIG2,'utf8'));await assert.rejects(()=>db.exec(fs.readFileSync(MIG2,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const T=async t=>(await db.query('select clinic_reception.text_supplies_included($1) r',[t])).rows[0].r;
 for(const [t,v] of [['اختبار حساسية (شامل المستلزمات)',true],['جلسة بوتوكس لمنطقة واحدة (شاملة المستلزمات ومادة الحقن)',true],['حقنة عضل/وريد (شاملة المستلزمات)',true],
   ['بذل استسقاء (شاملاً المستلزمات)',true],['تركٌب قسطرة البول (شاملاً القسطرة والمستلزمات)',true],['جلسة شاملة الأدوية',true],['كشف غير شامل المستلزمات',false],
   ['تحليل سكر عشوائي بالجهاز ( شامل ثمن الشريط )',false],['الرنين الارتوائي شامل صبغه 50مل',false],['رسم اعصاب شامل اشعه',false],['جلسة هيدرافيشال',false],[null,false]])
   assert.equal(await T(t),v,t);
 const SM=(a,p)=>call('clinic_reception_supplies_mode',[w,a,p]);
 await as(1);
 // 1) cash: the Sono name decides — plain → غير شاملة (705); «(شاملة المستلزمات)» → شاملة with no manual flag (685: the cream flag stays an exception)
 let x1=await visitS(hyd);await cmd('execute',{id:x1.o,location_id:L1});assert.equal(Number((await inv(x1.o)).amount),705);
 await db.exec('reset role');const ps=(await db.query("insert into pricing_services(name,category,base_price) values('جلسة هيدرافيشال (شاملة المستلزمات)','جلدية',600) returning id")).rows[0].id;
 await db.query('update clinic_reception.services set pricing_service_id=$1 where id=$2',[ps,hyd]);await as(1);
 let x2=await visitS(hyd);await cmd('execute',{id:x2.o,location_id:L1});let I=await inv(x2.o);
 assert.equal(Number(I.amount),685,'Sono text says شاملة');assert.match(I.description,/شاملة الأدوية والمستلزمات: بلاستر، جل تبريد$/);
 await as(4);await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']}).catch(()=>{});await as(1);await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']});
 await as(2);await cmd('member',{admin_id:id(2),capabilities:['view']}).catch(()=>{});await as(1);await cmd('member',{admin_id:id(2),capabilities:['view']});
 await as(2);let L=await SM('services',{q:'هيدرا'});assert.equal(L.rows[0].by_text,true);assert.equal(L.rows[0].included,false,'no manual flag needed');assert.match(L.rows[0].sono_name,/شاملة المستلزمات/);
 // 2) a contract quote: the entity's own name decides for that visit
 await db.exec('reset role');
 await db.exec(`alter table clinic_reception.order_quotes drop constraint if exists order_quotes_contract_id_fkey;
   create table if not exists t_entity_names(contract_id uuid, service_id uuid, name text);
   create or replace function clinic_reception.entity_service_name(p_contract uuid,p_service uuid,p_day date) returns jsonb language sql stable as $f$
     select (select jsonb_build_object('name',n.name,'list_id',null) from t_entity_names n where n.contract_id=p_contract and n.service_id=p_service limit 1)$f$;`);
 const C1='c1000000-0000-4000-8000-000000000001',C2='c1000000-0000-4000-8000-000000000002';
 await db.query("insert into t_entity_names values($1,$2,'هيدرافيشال للوجه'),($3,$2,'جلسة نضارة (شامل المستلزمات والأدوية)')",[C1,hyd,C2]);
 await as(1);let x3=await visitS(hyd);await db.exec('reset role');
 await db.query("insert into clinic_reception.order_quotes(order_id,workspace_id,contract_id,snapshot,authorization_ref,quoted_by) values($1,$2,$3,'{}',' ',$4)",[x3.o,w,C1,id(1)]);
 await as(1);let O=await SM('order',{order_id:x3.o});assert.equal(O.text_included,false,'entity text plain → غير شاملة even though Sono says شاملة');assert.equal(O.price_text,'هيدرافيشال للوجه');assert.equal(O.can_request,true);
 await cmd('execute',{id:x3.o,location_id:L1});assert.equal(Number((await inv(x3.o)).amount),705);
 // the reverse: Sono plain, the entity list says شامل
 await db.exec('reset role');await db.query('update clinic_reception.services set pricing_service_id=null where id=$1',[hyd]);await as(1);
 let x4=await visitS(hyd);await db.exec('reset role');
 await db.query("insert into clinic_reception.order_quotes(order_id,workspace_id,contract_id,snapshot,authorization_ref,quoted_by) values($1,$2,$3,'{}',' ',$4)",[x4.o,w,C2,id(1)]);
 await as(4);O=await SM('order',{order_id:x4.o});assert.equal(O.text_included,true);assert.equal(O.can_request,false);
 await assert.rejects(()=>SM('request',{order_id:x4.o,reason:'لايحة الشركة'}),/شاملة من نص قايمة الأسعار/);
 await as(1);await cmd('execute',{id:x4.o,location_id:L1});I=await inv(x4.o);assert.equal(Number(I.amount),685);assert.match(I.description,/شاملة الأدوية والمستلزمات/);
 // a cash visit of the same service is غير شاملة (Sono plain now)
 let x5=await visitS(hyd);await cmd('execute',{id:x5.o,location_id:L1});assert.equal(Number((await inv(x5.o)).amount),705);
 // 3) the manual flag still ADDS شاملة (an explicit exception)
 await as(2);await SM('set',{service_id:hyd,included:true});await as(1);let x6=await visitS(hyd);await cmd('execute',{id:x6.o,location_id:L1});assert.equal(Number((await inv(x6.o)).amount),685);
 await as(2);await SM('set',{service_id:hyd,included:false});await as(1);
 // finish check: a text-شاملة order does not nag
 await cmd('visit_close',{id:x4.v});
 // live test carries the body; rollback → back to 650000 (manual / request only)
 const LIVEF=fs.readFileSync('tests/supplies-included-by-list-text-live-rollback.sql','utf8'),M2=fs.readFileSync(MIG2,'utf8');
 assert.ok(LIVEF.includes(M2.slice(M2.indexOf('begin;\n')+7,M2.lastIndexOf('commit;')).trim()));assert.match(LIVEF.trim(),/rollback;$/);
 await db.exec('reset role');await db.exec(fs.readFileSync(RB2,'utf8'));await db.query('update clinic_reception.services set pricing_service_id=$1 where id=$2',[ps,hyd]);await as(1);
 let x7=await visitS(hyd);await cmd('execute',{id:x7.o,location_id:L1});assert.equal(Number((await inv(x7.o)).amount),705,'rollback: the text no longer decides');
 await db.exec('reset role');await db.exec(fs.readFileSync(MIG2,'utf8'));
 console.log('PASS supplies included by list text: text rule (12 real-style names incl. «غير شامل», «شامل ثمن الشريط», «ٌ»), cash → Sono name, contract → entity name (both directions), manual flag adds, request refused when the text already says شاملة, finish check, rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
