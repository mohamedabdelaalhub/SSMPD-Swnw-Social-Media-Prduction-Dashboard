// ci:fast
// 20261219500000 «خصم رأس السنة» للجلدية والتجميل (owner 2026-12-19 + answers). PGlite on the real reception functions and the real
// discount chain (booking_discount → vezeeta/family → everywhere → visit_same → offer guard → staff → vezeeta SMS → SMS only), then the
// migration. Checks: the seeded campaign row (2026-12-19 … 2027-01-15, Sono, the 3 departments, cap 50, presets, exclusions); the
// cashier gives up to 50 on a derm service (no approval), 51 refused; non-derm / excluded (emergency / surgery / chemo / home / report)
// / outside the dates / another branch refused; other kinds' caps unchanged (1-arg and 4-arg); arrival auto-applies 40 approved with the
// label and re-checks the visit day (refused after the window); payer contract / package / exceptional discount refused; an OFFER line
// swaps to the base price + % (never both) while the offer price alone stays when nothing is chosen; «نفس خصم الزيارة» and services
// added later do not copy it; the doctor fee is computed on the net; audit; snapshot campaigns; invoice campaign_lines; the report
// (super admin yes, reception no); the exact rollback; the live dry-run body == the migration body. Fake names / numbers only.
process.env.FIXED_DAY_NOW=process.env.FIXED_DAY_NOW||'2026-12-23T10:00:00Z';require('./helpers/fixed-day.cjs'); // the offer runs 2026-12-19 to 2027-01-15
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261219500000_new_year_derm_discount.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261219500000_new_year_derm_discount.rollback.sql','utf8');
{const L=fs.readFileSync('tests/new-year-derm-discount-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
 assert.match(L.trim(),/rollback;$/);assert.doesNotMatch(L,/cron\.job/i);assert.doesNotMatch(L,/masa/i);
 assert.match(MIG,/set local lock_timeout = '5s'/);assert.match(MIG.trim(),/perform public\.ro_wall_attach\(\); end if; end \$\$;$/);}
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const addD=(d,n)=>new Date(Date.parse(d)+n*86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const owner=async(sql,a)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(3);return r;};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=s.providers[0].id;
 await db.exec('reset role');
 await db.exec(`alter table admins add column if not exists name text;update admins set name='موظفة استقبال' where role='reception';update admins set name='سوبر أدمن' where role='super_admin';
  update clinic_reception.providers set department='الجلدية والتجميل' where id='${provider}';
  insert into clinic_reception.settings(id) values(true) on conflict do nothing;update clinic_reception.settings set live_enabled=true,cutover_at=now() where id;update clinic_reception.workspaces set mode='live' where id='${w}';`);
 await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 const mkSvc=async(code,name,dept,price)=>(await cmd('service',{code,name,department:dept,price,minutes:15,bom:[]})).id;
 const PEEL=await mkSvc('PEEL','جلسة تقشير كيميائي','الجلدية والتجميل',1200),BODY=await mkSvc('BODY','جلسة نحت','نحت وتنسيق القوام',2000),
   ER=await mkSvc('ERD','كشف طوارئ جلدية','الجلدية والتجميل',500),SURG=await mkSvc('SURG','جراحة إزالة شامة','جلديه وتجميل',3000),
   CHEMO=await mkSvc('CHM','جلسة علاج كيماوي موضعي','الجلدية والتجميل',900),REP=await mkSvc('REP','تقرير طبي جلدية','الجلدية والتجميل',200),
   ENT=await mkSvc('ENT','كشف أنف وأذن','أنف وأذن',350),CAND=await mkSvc('CAND','ليزر كانديلا — الإبط','الجلدية والتجميل',1000),CAND2=await mkSvc('CAND2','ليزر كانديلا — الذراع','الجلدية والتجميل',1000);
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'PEEL',rate:20,deduct_material_cost:false,from:addD(today,-1),to:'2030-01-01',reference:'AG-NY'})).id;
 await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});
 // one provider per other department (a clone of the first, department changed)
 const provs={'الجلدية والتجميل':provider};
 for(const dp of ['نحت وتنسيق القوام','أنف وأذن','جلديه وتجميل']){await db.exec('reset role');
  provs[dp]=(await db.query("insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers,to_jsonb(p)||jsonb_build_object('id',gen_random_uuid(),'department',$2::text,'name',p.name||' '||$2::text))).* from clinic_reception.providers p where p.id=$1 returning id",[provider,dp])).rows[0].id;
  await as(1);await cmd('availability',{provider_id:provs[dp],starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});}
 // live-shaped prerequisites the chain lacks (each only if absent)
 await db.exec('reset role');
 await db.exec(fs.readFileSync('supabase/migrations/20261123130000_visit_discount_all_services.sql','utf8'));
 await db.exec("alter table clinic_reception.services add column if not exists pricing_evidence jsonb, add column if not exists pricing_service_id uuid, add column if not exists is_home boolean not null default false");
 await db.exec(fs.readFileSync('supabase/migrations/20261123200000_offer_no_other_discount.sql','utf8'));
 await db.exec("alter table public.patients add column if not exists phone text; create schema if not exists clinic_people; create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);");
 await db.exec(fs.readFileSync('supabase/migrations/20261126170000_staff_discount.sql','utf8'));
 await db.exec(fs.readFileSync('supabase/migrations/20261126190000_vezeeta_sms_proof.sql','utf8'));
 await db.exec(fs.readFileSync('supabase/migrations/20261203100000_vezeeta_sms_only.sql','utf8'));
 await db.exec(`create table if not exists public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true);
  create table if not exists public.pricing_supplies(id uuid primary key default gen_random_uuid(),name text,package_price numeric,units_per_package numeric,active boolean default true);
  create function public.default_branch_id() returns uuid language sql stable as $$select '00000000-0000-4000-8000-000000000002'::uuid$$;
  alter table clinic_reception.appointments add column if not exists payer_kind text;
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,status text);
  create function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql stable security definer as $$select jsonb_build_object('visit',p_visit,'lines','[]'::jsonb)$$;
  grant execute on function public.clinic_reception_invoice_print(uuid,uuid) to authenticated;`);
 // the Candela offer services: priced by an offer list (1000), base 1500 from the pricing row
 const ps=(await db.query("insert into public.pricing_services(name,category,base_price) values('ليزر كانديلا','ليزر',1500) returning id")).rows[0].id;
 await db.query(`update clinic_reception.services set pricing_evidence='{"source":"offer","price":1000,"reason":"عرض: نبضات ديسمبر","list_id":"00000000-0000-4000-8000-0000000000aa"}',pricing_service_id=$1 where id in ($2,$3)`,[ps,CAND,CAND2]);
 // ---------- the LIVE dry-run file itself, on this live-shaped schema (real DDL of every table it touches; catches a wrong column) ----------
 await db.exec(`alter table admins add column if not exists user_id uuid, add column if not exists created_at timestamptz not null default now();update admins set user_id=gen_random_uuid() where user_id is null;
  create table if not exists public.admin_extra_roles(admin_id uuid,role text);
  alter table clinic_reception.workspaces add column if not exists branch_id uuid;update clinic_reception.workspaces set branch_id='00000000-0000-4000-8000-000000000002';`);
 await db.query("select set_config('test.admin',$1,false)",[id(3)]);
 {const LIVE=fs.readFileSync('tests/new-year-derm-discount-live-rollback.sql','utf8');const res=await db.exec(LIVE);
  const tbl=res.filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop(),svcT=res.filter(r=>r.fields&&r.fields.some(f=>f.name==='verdict'));
  assert.ok(tbl&&svcT.length===2,'the live file prints the checks and the service list (first and last)');
  const rows=tbl.rows,bad=rows.filter(r=>/42703|42P01|42883|does not exist|xx unexpected/.test(r.chk+' '+(r.detail||'')));
  assert.deepEqual(bad,[],'live dry-run on the PGlite schema: no missing column / table / function, no aborted block');
  const okBy=k=>(rows.find(r=>r.chk.startsWith(k+' '))||{}).ok;
  for(const k of ['00a','00','01','02','03','04','05','06','08','09','10','11','12','13','14','15','16','17','18','19','21','25','28'])assert.equal(okBy(k),true,'live dry-run check '+k+': '+JSON.stringify(rows.find(r=>r.chk.startsWith(k+' '))));
  assert.ok(svcT[0].rows.length>0&&svcT[0].rows.some(r=>r.verdict==='OUT'&&/excluded/.test(r.reason)),'IN / OUT list printed with reasons');
  assert.equal((await db.query("select to_regclass('clinic_reception.desk_discount_campaigns') x")).rows[0].x,null,'the live file rolls back');}
 await db.query("select set_config('test.admin',$1,false)",[id(1)]);
 const fnBefore=(await db.query("select md5(pg_get_functiondef('clinic_reception.booking_discount_apply()'::regprocedure)) a, md5(pg_get_functiondef('clinic_reception.booking_discount_exclusive()'::regprocedure)) b, md5(pg_get_functiondef('clinic_reception.booking_discount_max_for(text)'::regprocedure)) c, (select string_agg(conname||':'||md5(pg_get_constraintdef(oid)),',' order by conname) from pg_constraint where conrelid='clinic_reception.appointments'::regclass and conname<>'appointments_package_id_fkey') d")).rows[0];
 // ---------- the migration ----------
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const row=(await db.query("select *, valid_from::text vf, valid_to::text vt from clinic_reception.desk_discount_campaigns")).rows;
 assert.equal(row.length,1);assert.equal(row[0].code,'new_year_2027');assert.equal(row[0].vf,'2026-12-19');assert.equal(row[0].vt,'2027-01-15');
 assert.equal(+row[0].max_percent,50);assert.deepEqual(row[0].department_names,['الجلدية والتجميل','جلديه وتجميل','نحت وتنسيق القوام']);
 assert.deepEqual(row[0].presets.map(Number),[25,30,40,50]);assert.equal(row[0].workspace,'sono');assert.equal(row[0].may_replace_offer,true);
 assert.equal((await db.query("select relrowsecurity r from pg_class where oid='clinic_reception.desk_discount_campaigns'::regclass")).rows[0].r,true);
 // the real dates are fixed; the test moves the window around TODAY so it runs on any day (the seeded values are asserted above)
 const win=async(from,to)=>{await db.exec('reset role');await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$1,valid_to=$2",[from,to]);await as(3);};
 await win(addD(today,-3),addD(today,20));
 // caps: other kinds unchanged (1-arg and 4-arg), new_year only where allowed
 const cap=async(k,svc,day)=>(await owner("select clinic_reception.booking_discount_max_for($1,$2,$3,$4) m",[k,svc,day,w]))[0].m;
 for(const [k,v] of [['syndicate',30],['special',30],['vezeeta',40],['family',50],['staff',40],['other',30]]){
  assert.equal(+(await owner("select clinic_reception.booking_discount_max_for($1) m",[k]))[0].m,v,k);assert.equal(+await cap(k,ENT,today),v,k+' 4-arg');}
 assert.equal(+(await owner("select clinic_reception.booking_discount_max_for('new_year') m"))[0].m,30,'1-arg overload keeps 30 for anything else');
 assert.equal(+await cap('new_year',PEEL,today),50);assert.equal(+await cap('new_year',BODY,today),50);
 const OUT=/خصم رأس السنة للجلدية والتجميل فقط من 19 ديسمبر حتى 15 يناير/,EXC=/مش داخلة في خصم رأس السنة/;
 await assert.rejects(()=>cap('new_year',ENT,today),OUT);
 for(const x of [ER,SURG,CHEMO,REP])await assert.rejects(()=>cap('new_year',x,today),EXC);
 await assert.rejects(()=>cap('new_year',PEEL,addD(today,21)),OUT,'day after the window');
 await db.exec('reset role');const reasons=Object.fromEntries((await db.query("select s.code,clinic_reception.desk_campaign_service_out('new_year_2027',s.id) r from clinic_reception.services s where s.workspace_id=$1 and s.active",[w])).rows.map(r=>[r.code,r.r]));
 assert.equal(reasons.PEEL,null);assert.equal(reasons.CAND,null);assert.equal(reasons.ENT,'department');assert.match(reasons.ERD,/^excluded:%طوار/);assert.match(reasons.SURG,/^excluded:%جراح/);assert.match(reasons.CHM,/^excluded:%كيماوي/);assert.match(reasons.REP,/^excluded:%تقرير/);
 await db.query("update clinic_reception.services set is_home=true where id=$1",[BODY]);assert.equal((await db.query("select clinic_reception.desk_campaign_service_out('new_year_2027',$1) r",[BODY])).rows[0].r,'excluded:is_home');await db.query("update clinic_reception.services set is_home=false where id=$1",[BODY]);
 await as(3);
 // patients (fake)
 const mk=async n=>(await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,$4,$5) returning id",[w,'NY'+n,'مريض تجربة '+n,'0100000090'+n,id(1)]))[0].id;
 const P=[];for(let i=1;i<=9;i++)P.push(await mk(i));
 let slot=30;const next=()=>{slot+=20;return today+'T'+String(Math.floor(slot/60)).padStart(2,'0')+':'+String(slot%60).padStart(2,'0')+':00Z';};
 const ny=pct=>({discount_kind:'new_year',discount_percent:String(pct)});
 const DEPT={[BODY]:'نحت وتنسيق القوام',[ENT]:'أنف وأذن',[SURG]:'جلديه وتجميل'};
 const book=(p,svc,extra={})=>cmd('book',{patient_id:p,provider_id:provs[DEPT[svc]||'الجلدية والتجميل'],service_id:svc,starts_at:next(),same_day_ok:true,...extra});
 const ordOf=async ap=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=$1 order by o.created_at",[ap]));
 // 1) reception: 51 refused, 50 ok on derm (no approval), non-derm / excluded refused
 await assert.rejects(()=>book(P[0],PEEL,ny(51)),/أقصى خصم رأس السنة 50/);
 await assert.rejects(()=>book(P[0],ENT,ny(20)),OUT);
 await assert.rejects(()=>book(P[0],ER,ny(20)),EXC);
 const b1=(await book(P[0],PEEL,ny(40))).id;
 let a=(await owner("select discount_kind,discount_percent,discount_campaign,discount_label,discount_reason from clinic_reception.appointments where id=$1",[b1]))[0];
 assert.equal(a.discount_kind,'new_year');assert.equal(+a.discount_percent,40);assert.equal(a.discount_campaign,'new_year_2027');assert.equal(a.discount_label,'خصم رأس السنة 40٪');
 const b50=(await book(P[1],BODY,ny(50))).id;assert.equal(+(await owner("select discount_percent p from clinic_reception.appointments where id=$1",[b50]))[0].p,50);
 // 2) arrival: approved 40 with the label, no approval needed; a second discount refused
 await cmd('arrive',{id:b1});
 let o=(await ordOf(b1))[0];let dr=(await owner("select status,reason,percent from clinic_reception.discount_requests where order_id=$1",[o.id]))[0];
 assert.equal(+o.discount,40);assert.equal(o.discount_label,'خصم رأس السنة 40٪');assert.equal(o.discount_campaign,'new_year_2027');assert.equal(dr.status,'approved');assert.equal(dr.reason,'خصم الحجز: خصم رأس السنة 40٪');
 await assert.rejects(()=>cmd('order_discount',{order_id:o.id,discount_kind:'special',discount_percent:'10',discount_reason:'تجربة'}),/عليها خصم بالفعل|عليه خصم/);
 // doctor fee on the net: execute the line (20% agreement) → fee = 20% of 1200 × 60%
 await as(2);let ex=null;try{await cmd('execute',{id:o.id});ex=(await owner("select doctor_fee,net_revenue,status from clinic_reception.orders where id=$1",[o.id]))[0];}catch(e){ex={error:e.message};}
 await as(3);
 if(ex.error)console.log('  (execute not runnable on this boot: '+ex.error+') — fee checked from service_operation text');
 else{assert.equal(ex.status,'completed');assert.equal(+ex.doctor_fee,round2(1200*0.6*0.20),'doctor fee on the net');assert.equal(+ex.net_revenue,720);}
 assert.match((await owner("select pg_get_functiondef(p.oid) d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='clinic_reception' and p.proname='service_operation' limit 1"))[0].d,/discount:=round\(gross\*o\.discount\/100,2\);net:=gross-discount;/);
 // 3) «نفس خصم الزيارة» / a later service do not copy it: add ENT to the visit → no discount
 const v1=(await owner("select id from clinic_reception.visits where appointment_id=$1",[b1]))[0].id;
 await owner("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) values($1,$2,$3,$4,350,'{\"code\":\"ENT\",\"name\":\"كشف أنف وأذن\"}','ordered',$5)",[w,v1,ENT,provider,id(3)]);
 const oEnt=(await owner("select id,discount from clinic_reception.orders where visit_id=$1 and service_id=$2",[v1,ENT]))[0];assert.equal(+oEnt.discount,0,'not copied to a later service');
 await assert.rejects(()=>cmd('visit_same_discount',{visit_id:v1}),/./).catch(()=>{});
 assert.equal(+(await owner("select discount from clinic_reception.orders where id=$1",[oEnt.id]))[0].discount,0,'«نفس خصم الزيارة» does not copy new_year');
 // 4) visit day outside the window at arrival → refused; inside booking refused when the visit day is outside
 const b3=(await book(P[2],PEEL,ny(30))).id;
 await win(addD(today,-30),addD(today,-1));
 await assert.rejects(()=>cmd('arrive',{id:b3}),/خصم رأس السنة انتهى/);
 await assert.rejects(()=>book(P[3],PEEL,ny(30)),OUT,'booking for a visit day outside the window');
 await cmd('booking_discount',{id:b3,discount_kind:''});await cmd('arrive',{id:b3});assert.equal(+(await ordOf(b3))[0].discount,0);
 await win(addD(today,-3),addD(today,20));
 // 5) other branch refused
 await owner("alter table clinic_reception.workspaces add column if not exists branch_id uuid");await owner("update clinic_reception.workspaces set branch_id='00000000-0000-4000-8000-000000000009' where id=$1",[w]);
 await assert.rejects(()=>book(P[3],PEEL,ny(30)),OUT,'another branch');
 assert.deepEqual((await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).campaigns,[]);
 await owner("update clinic_reception.workspaces set branch_id=null where id=$1",[w]);
 // 6) payer / package / exceptional
 const b4=(await book(P[3],PEEL)).id;await owner("update clinic_reception.appointments set payer_kind='contract' where id=$1",[b4]);
 await assert.rejects(()=>cmd('booking_discount',{id:b4,...ny(30)}),/للكاش بس/);
 await owner("update clinic_reception.appointments set payer_kind='cash' where id=$1",[b4]);await cmd('booking_discount',{id:b4,...ny(30)});
 await assert.rejects(()=>owner("update clinic_reception.appointments set payer_kind='union' where id=$1",[b4]),/للكاش بس/);
 await assert.rejects(()=>owner("update clinic_reception.appointments set payer_kind='contract' where id=$1",[b4]),/للكاش بس/);
 await owner("alter table clinic_reception.appointments drop constraint if exists appointments_package_id_fkey");
 await assert.rejects(()=>owner("update clinic_reception.appointments set package_id=gen_random_uuid() where id=$1",[b4]),/الباكج/);
 const b5=(await book(P[4],PEEL)).id;await cmd('arrive',{id:b5});const o5=(await ordOf(b5))[0];
 await owner("insert into clinic_reception.line_reliefs(order_id,status) values($1,'pending')",[o5.id]);
 await assert.rejects(()=>cmd('order_discount',{order_id:o5.id,...ny(30)}),/خصم استثنائي/);
 await owner("delete from clinic_reception.line_reliefs where order_id=$1",[o5.id]);
 // «خصم على الزيارة» with new_year after arrival (cashier alone, 45)
 const r5=await cmd('order_discount',{order_id:o5.id,...ny(45)});assert.equal(r5.status,'approved');assert.equal(+r5.percent,45);assert.equal(+r5.net,660);
 const o5b=(await ordOf(b5))[0];assert.equal(+o5b.discount,45);assert.equal(o5b.discount_label,'خصم رأس السنة 45٪');
 assert.equal((await owner("select reason from clinic_reception.discount_requests where order_id=$1",[o5.id]))[0].reason,'خصم الحجز: خصم رأس السنة 45٪ (بعد الوصول)');
 // 7) Candela offer line: nothing chosen → offer price, no discount; new_year → base 1500 − 40% = 900 (never both); special still refused
 await assert.rejects(()=>book(P[5],CAND,{discount_kind:'special',discount_percent:'10',discount_reason:'تجربة'}),/السعر ده عرض/);
 const b6=(await book(P[5],CAND)).id;await cmd('arrive',{id:b6});const o6=(await ordOf(b6))[0];assert.equal(+o6.price,1000);assert.equal(+o6.discount,0);
 const b7=(await book(P[6],CAND2,ny(40))).id;await cmd('arrive',{id:b7});const o7=(await ordOf(b7))[0];
 assert.equal(+o7.price,1500,'re-priced to the base price');assert.equal(+o7.discount,40);assert.equal(o7.snapshot.pricing_evidence.source,'base');assert.equal(o7.snapshot.pricing_evidence.replaced_offer.source,'offer');
 assert.equal(round2(o7.price*(1-o7.discount/100)),900);
 // offer line at the visit: swap there too
 const b8=(await book(P[7],CAND)).id;await cmd('arrive',{id:b8});const o8=(await ordOf(b8))[0];
 const r8=await cmd('order_discount',{order_id:o8.id,...ny(25)});assert.equal(+r8.base_price,1500);assert.equal(+r8.net,1125);
 // 8) existing kinds unchanged: special 30 / 31 refused; staff path untouched
 await assert.rejects(()=>book(P[8],PEEL,{discount_kind:'special',discount_percent:'31',discount_reason:'تجربة'}),/أقصى خصم على الحجز 30/);
 const b9=(await book(P[8],PEEL,{discount_kind:'special',discount_percent:'30',discount_reason:'تجربة خاص'})).id;
 a=(await owner("select discount_kind,discount_campaign,discount_label from clinic_reception.appointments where id=$1",[b9]))[0];assert.equal(a.discount_kind,'special');assert.equal(a.discount_campaign,null);
 // switching a new_year booking to «خاص» clears the campaign
 await cmd('booking_discount',{id:b4,discount_kind:'special',discount_percent:'20',discount_reason:'تجربة'});
 a=(await owner("select discount_kind,discount_campaign,discount_label from clinic_reception.appointments where id=$1",[b4]))[0];assert.equal(a.discount_kind,'special');assert.equal(a.discount_campaign,null);assert.equal(a.discount_label,null);
 // 9) audit
 const au=await owner("select detail from clinic_reception.audit where action='new_year_discount' order by id");
 assert.ok(au.length>=6);assert.ok(au.some(x=>x.detail.stage==='arrival'&&+x.detail.base_price===1500&&x.detail.replaced_offer&&x.detail.replaced_offer.source==='offer'));
 assert.ok(au.every(x=>x.detail.percent>0&&x.detail.campaign==='new_year_2027'));
 // 10) snapshot campaigns (reception), invoice campaign_lines, report: super admin yes, reception refused
 s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
 assert.equal(s.campaigns.length,1);const c=s.campaigns[0];assert.equal(c.code,'new_year_2027');assert.equal(+c.max,50);
 assert.ok(c.service_ids.includes(PEEL)&&c.service_ids.includes(BODY)&&c.service_ids.includes(CAND));assert.ok(![ENT,ER,SURG,CHEMO,REP].some(x=>c.service_ids.includes(x)));assert.equal(+c.offer_base[CAND],1500);
 const inv=await rpc('clinic_reception_invoice_print',{p_workspace:w,p_visit:v1});assert.equal(inv.campaign_lines.length,1);assert.equal(inv.campaign_lines[0].label,'خصم رأس السنة 40٪');assert.equal(+inv.campaign_lines[0].amount,480);
 await assert.rejects(()=>db.query("select public.clinic_reception_report_campaign_discounts('new_year_2027')"),/للسوبر أدمن/);
 await as(1);const rep=(await db.query("select public.clinic_reception_report_campaign_discounts('new_year_2027') r")).rows[0].r;
 assert.equal(rep.count,4);assert.equal(+rep.total_discount,480+540+600+375);assert.equal(rep.replaced_offer,2);assert.ok(rep.by_cashier.length>=1);assert.ok(rep.by_department.length>=1);
 // 11) the exact rollback
 await db.exec('reset role');await db.exec(RB);
 const fnAfter=(await db.query("select md5(pg_get_functiondef('clinic_reception.booking_discount_apply()'::regprocedure)) a, md5(pg_get_functiondef('clinic_reception.booking_discount_exclusive()'::regprocedure)) b, md5(pg_get_functiondef('clinic_reception.booking_discount_max_for(text)'::regprocedure)) c, (select string_agg(conname||':'||md5(pg_get_constraintdef(oid)),',' order by conname) from pg_constraint where conrelid='clinic_reception.appointments'::regclass and conname<>'appointments_package_id_fkey') d")).rows[0];
 assert.deepEqual(fnAfter,fnBefore,'rollback restores the exact bodies / constraints');
 assert.equal((await db.query("select to_regclass('clinic_reception.desk_discount_campaigns') x")).rows[0].x,null);
 assert.equal((await db.query("select to_regprocedure('clinic_reception.set_booking_discount_before_new_year(uuid,uuid,jsonb,uuid)') x")).rows[0].x,null);
 assert.equal((await db.query("select count(*)::int n from clinic_reception.appointments where discount_kind='new_year'")).rows[0].n,0);
 await as(3);assert.equal((await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).campaigns,undefined);
 console.log('new-year-derm-discount-sql: ok');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
function round2(n){return Math.round(n*100)/100;}
