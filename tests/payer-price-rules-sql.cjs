// 20261201030000 payer_price / payer_options read the contract group rules (gap found in the #1057 dry run, main 7 2026-12-01).
// Real reception functions (PGlite, tests/helpers/reception.cjs) + 20261123070000; clinic_prices.resolve_contract_rules is a stub with
// the live contract: price from the rule's source list ± percent, an exception when the source list is not active.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const w=await rpc('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const yday=new Date(Date.parse(date)-86400000).toISOString().slice(0,10);
 const snap=()=>rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:new Date(Date.parse(date)+86400000).toISOString().slice(0,10)}),cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 let s=await snap();const provider=s.providers[0].id,dept=s.providers[0].department||s.providers[0].specialty;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 await cmd('service',{code:'KSF',name:'كشف تجريبي',department:dept,price:500,minutes:15,bom:[]});
 s=await snap();const svc=s.services.find(x=>x.code==='KSF').id;
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'KSF',rate:20,deduct_material_cost:false,from:yday,to:'2030-01-01',reference:'AG1'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00:00Z',ends_at:date+'T21:00:00Z'});
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await db.exec('reset role');await db.exec(`
  create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text not null,category text not null);
  create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid not null references public.contracting_entities(id),status text not null,start_date date,end_date date);
  create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text);
  alter table clinic_reception.services add column pricing_service_id uuid;
  create schema clinic_prices;
  create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text not null,version int not null default 1,contract_id uuid,mode text,fallback text not null,discount_percent numeric,discount_amount numeric,valid_from date not null,valid_to date not null,status text not null);
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null,service_id uuid not null,fixed_price numeric,discount_percent numeric,discount_amount numeric);
  create table clinic_prices.contract_price_rules(id uuid primary key default gen_random_uuid(),contract_id uuid not null,group_code text not null,source text not null,source_list_id uuid,adjust_percent numeric not null default 0,rounding numeric not null default 1);
  create function clinic_prices.resolve_contract_rules(p_service uuid,p_base numeric,p_date date,p_contract uuid) returns jsonb language plpgsql stable as $$
  declare r record;src numeric;begin
   if not exists(select 1 from clinic_prices.contract_price_rules where contract_id=p_contract) then return null;end if;
   if not exists(select 1 from public.contracting_entity_contracts where id=p_contract and status='active') then raise exception 'عقد الجهة غير ساري في تاريخ الخدمة';end if;
   select * into r from clinic_prices.contract_price_rules where contract_id=p_contract limit 1;
   select i.fixed_price into src from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id where i.list_id=r.source_list_id and i.service_id=p_service and l.status='active';
   if src is null then raise exception 'الخدمة مالهاش سعر في لايحة المصدر لعقد الجهة — الاستقبال هيأكد';end if;
   return jsonb_build_object('price',round(src*(1+r.adjust_percent/100)/r.rounding)*r.rounding,'rule',r.group_code,'source_list_id',r.source_list_id,'reason','لائحة سونو 2026 − 30%');end $$;
  create table public.contract_patient_links(id uuid primary key default gen_random_uuid(),contract_id uuid not null,patient_id uuid not null,member_reference text,insurance_plan_id uuid,linked_from date not null,linked_until date,linked_by uuid);
  create schema storage;create table storage.objects(bucket_id text,name text);`);
 const one=async(sql,a)=>(await db.query(sql,a)).rows[0];
 const ent=async(n,c)=>(await one("insert into public.contracting_entities(name,category) values($1,$2) returning id",[n,c])).id;
 const con=async(e,st)=>(await one("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,$2,$3) returning id",[e,st,yday])).id;
 const cOwn=await con(await ent('ميد نت','insurance'),'active');                 // its own active list: must stay exactly as before
 const cRule=await con(await ent('نقابة التجاريين','unions'),'active');          // rules only, source list active
 const cDraft=await con(await ent('عناية Enaya','insurance'),'active');          // rules only, source list still a draft
 const cNeg=await con(await ent('ميد كارد','insurance'),'negotiating');          // rules only, not active
 const ps=(await one("insert into public.pricing_services(name) values('كشف') returning id")).id;await db.query("update clinic_reception.services set pricing_service_id=$1 where id=$2",[ps,svc]);
 const own=(await one("insert into clinic_prices.lists(name,contract_id,fallback,valid_from,valid_to,status) values('لائحة ميد نت',$1,'block',$2,'2030-01-01','active') returning id",[cOwn,yday])).id;
 await db.query("insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,400)",[own,ps]);
 const sono=(await one("insert into clinic_prices.lists(name,fallback,valid_from,valid_to,status) values('لائحة أسعار سونو 2026 — مرجع التعاقدات','block','2026-01-01','2099-12-31','active') returning id")).id;
 const synd=(await one("insert into clinic_prices.lists(name,fallback,valid_from,valid_to,status) values('لائحة نقابة الأطباء 2026','block','2026-01-01','2099-12-31','draft') returning id")).id;
 await db.query("insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$3,500),($2,$3,300)",[sono,synd,ps]);
 for(const [k,l,p] of [[cRule,sono,-30],[cDraft,synd,0],[cNeg,sono,-25]])await db.query("insert into clinic_prices.contract_price_rules(contract_id,group_code,source,source_list_id,adjust_percent) values($1,'consult','list',$2,$3)",[k,l,p]);
 const arch=(await one("insert into public.patients(id) values(gen_random_uuid()) returning id")).id;
 const A=(await one("insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values($1,$2,'F1','مريض 1','01000000000',$3) returning id",[w,arch,id(1)])).id;
 const proof='u/'+w+'/auth1.jpg';await db.query("insert into storage.objects values('booking-discount-cards',$1)",[proof]);
 await db.exec('update clinic_reception.settings set live_enabled=true,cutover_at=now()').catch(()=>{});
 await db.exec(fs.readFileSync('supabase/migrations/20261123070000_booking_payer_kind.sql','utf8'));await db.exec('rollback').catch(()=>{});
 const opts=async()=>{await as(3);const o=await rpc('clinic_reception_payer_options',{p_workspace:w,p_service:svc,p_day:date});await db.exec('reset role');return o.contracts;};
 const before=await opts();assert.deepEqual(before.map(c=>c.entity_name),['ميد نت'],'before: only the contract with its own list');
 // apply (twice: re-run safe)
 const M=fs.readFileSync('supabase/migrations/20261201030000_payer_price_rules.sql','utf8');await db.exec(M);await db.exec(M);
 const after=await opts();const by=n=>after.find(c=>c.entity_name===n);
 assert.deepEqual(after.map(c=>c.entity_name).sort(),['عناية Enaya','ميد نت','نقابة التجاريين'].sort(),'rule contracts listed; negotiating one not');
 assert.deepEqual(JSON.parse(JSON.stringify({p:by('ميد نت').price,b:by('ميد نت').blocked,l:by('ميد نت').list_name})),{p:before[0].price,b:before[0].blocked,l:before[0].list_name},'own-list contract unchanged');
 assert.equal(+by('نقابة التجاريين').price,350,'Sono 500 − 30 %');assert.equal(by('نقابة التجاريين').blocked,false);assert.equal(by('نقابة التجاريين').source,'contract_rule');
 assert.equal(by('عناية Enaya').blocked,true,'draft source list → blocked');assert.equal(by('عناية Enaya').price,null);assert.match(by('عناية Enaya').reason,/مالهاش سعر/);
 // booking as reception: the rule contract books at 350, the draft one is refused, the negotiating one is refused
 await as(3);const ct={payer_kind:'contract',payer_coupon_no:'TG-1',payer_auth_ref:'AP-1',payer_coverage_percent:'70',payer_proof_path:proof};
 const book=(k,t)=>cmd('book',{patient_id:A,provider_id:provider,service_id:svc,starts_at:date+t,same_day_ok:true,...ct,payer_contract_id:k});
 const b1=(await book(cRule,'T05:00:00Z')).id;const ap=(await snap()).appointments.find(x=>x.id===b1);
 assert.equal(+ap.payer_price,350,'booked at the rule price');assert.equal(ap.payer_entity_name,'نقابة التجاريين');
 await assert.rejects(()=>book(cDraft,'T06:00:00Z'),/مش في قايمة أسعار الجهة/,'blocked service refused at save');
 await assert.rejects(()=>book(cNeg,'T07:00:00Z'),/مش متفعّل/,'negotiating contract refused');
 // rollback → the form is back to before
 await db.exec('reset role');await db.query("delete from clinic_reception.appointments");await db.exec(fs.readFileSync('supabase/rollbacks/20261201030000_payer_price_rules.rollback.sql','utf8'));
 const back=await opts();assert.deepEqual(back.map(c=>c.entity_name),['ميد نت']);assert.equal(back[0].price,before[0].price);
 assert.equal((await db.query("select to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') p")).rows[0].p,null);
 console.log('PASS payer price rules: own-list contract unchanged, active rule contract listed at its rule price (500 − 30% = 350) and booked, draft-list contract «محجوبة» and refused at save, negotiating not listed, re-run safe, rollback restores the form');
})().catch(e=>{console.error(e);process.exit(1);});
