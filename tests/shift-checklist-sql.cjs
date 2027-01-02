// ci:fast
// 20261218900000 «مهام الشيفت اليومية» phase 1 (owner 2026-12-18). PGlite on stand-in tables shaped like live:
// seed (7 morning / 8 evening, no «التجميل والليزر» task), the 16:00 cutoff decides the list from the employee's shift, automatic
// sources read the clinic's own records, manual tick = own row / today / manual tasks only, follow-up + editor = managers only,
// hidden task leaves the list, anon / authenticated cannot call the internal functions, double apply refused, rollback removes all,
// live dry-run body == migration body.
require('./helpers/fixed-day.cjs'); // noon: a shift opened an hour ago must be before the 23:59 cutoff (failed 00:59-01:00 Cairo)
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261218900000_shift_checklist.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218900000_shift_checklist.rollback.sql','utf8');
{const L=fs.readFileSync('tests/shift-checklist-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const u=n=>'30000000-0000-4000-8000-0000000000'+String(n).padStart(2,'0');
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows,one=async(s,p)=>(await q(s,p))[0].r;
 const as=async(id,roles)=>{await db.query("select set_config('test.admin',$1,false),set_config('test.roles',$2,false)",[id||'',roles||'']);};
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text);
  insert into public.admins values('${u(1)}','استقبال تجريبي 1'),('${u(2)}','استقبال تجريبي 2'),('${u(9)}','مدير تجريبي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable as $$select p = any(string_to_array(coalesce(current_setting('test.roles',true),''),','))$$;
  create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text,training boolean default false);
  insert into clinic_reception.workspaces values('${u(50)}','live',false),('${u(51)}','trial',false);
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text,opened_at timestamptz);
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,opened_by uuid,opened_at timestamptz);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,status text,starts_at timestamptz,created_at timestamptz,confirmed_at timestamptz);
  create table clinic_reception.doctor_sessions(workspace_id uuid,provider_id uuid,session_date date,status text,arrived_at timestamptz);
  create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text);
  create table clinic_reception.visit_usage(order_id uuid);
  create table clinic_reception.movements(workspace_id uuid,source_id uuid,kind text);
  create function clinic_reception.visit_missing_billable(p uuid) returns jsonb language sql stable as $$select case when p='${u(21)}'::uuid then '[{"x":1}]'::jsonb else '[]'::jsonb end$$;
  create table public.patient_files(id uuid primary key default gen_random_uuid(),uploaded_by uuid,uploaded_at timestamptz);
  create table clinic_finance.desk_payouts(workspace_id uuid,provider_id uuid,created_at timestamptz);
  create table clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),created_at timestamptz);
  create table public.social_comments(id text primary key,status text,commented_at timestamptz);`);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 // seed
 const seed=await q("select list,count(*)::int n from public.shift_checklist_tasks group by list order by list");
 assert.deepEqual(seed,[{list:'evening',n:8},{list:'morning',n:7}],'7 morning + 8 evening');
 assert.equal((await q("select count(*)::int n from public.shift_checklist_tasks where title like '%التجميل%' and title not like 'حساب الأطباء%'"))[0].n,0,'no separate beauty/laser task');
 assert.equal((await q("select to_char(evening_from,'HH24:MI') r from public.shift_checklist_settings"))[0].r,'16:00','cutoff 16:00');
 // fixtures: u1 opened a shift 1 h ago, registered one visit; one booking today not confirmed; doctor P1 booked and arrived, P2 booked not arrived
 await db.exec(`insert into clinic_reception.shifts(workspace_id,cashier_id,status,opened_at) values('${u(50)}','${u(1)}','open',greatest(now()-interval '1 hour',(clinic_reception.business_day(now())+interval '4 hours') at time zone 'Africa/Cairo'));
  insert into clinic_reception.visits values('${u(20)}','${u(50)}','${u(1)}',now()),('${u(21)}','${u(50)}','${u(2)}',now()),('${u(22)}','${u(51)}','${u(1)}',now());
  insert into clinic_reception.appointments(workspace_id,provider_id,status,starts_at,created_at,confirmed_at) values
   ('${u(50)}','${u(60)}','booked',now()-interval '1 minute',now()-interval '2 days',null),
   ('${u(50)}','${u(61)}','arrived',now()-interval '2 minutes',now()-interval '2 days',null),
   ('${u(50)}','${u(60)}','booked',now()-interval '3 minutes',now()-interval '10 minutes',null);
  insert into clinic_reception.doctor_sessions values('${u(50)}','${u(60)}',clinic_reception.business_day(now()),'arrived',now());
  insert into public.social_comments values('c1','new',now());`);
 // not reception → hidden, and cannot tick
 await as(u(9),'general_manager');assert.equal((await one('select public.shift_checklist_mine() r')).show,false,'manager has no card');
 await as(u(1),'reception');
 await db.exec("update public.shift_checklist_settings set evening_from='23:59'");
 let m=await one('select public.shift_checklist_mine() r');
 assert.equal(m.show,true);assert.equal(m.list,'morning','shift opened before the cutoff → morning');assert.equal(m.total,7);
 const by=(x,t)=>x.tasks.find(k=>k.title===t);
 assert.equal(by(m,'تسجيل الحالات').state,'auto','own visit in the live workspace');assert.match(by(m,'تسجيل الحالات').sub,/^1 حالة/);
 assert.equal(by(m,'التأكيد على حضور الأطباء').state,'none');assert.equal(by(m,'التأكيد على حضور الأطباء').sub,'1 من 2 حضروا');
 assert.equal(by(m,'التأكيد على المرضى').state,'none');assert.equal(by(m,'التأكيد على المرضى').sub,'1 من 1 لم تُؤكَّد بعد','walk-in and arrived excluded');
 assert.equal(by(m,'تسجيل الأرشيف').state,'none');assert.equal(by(m,'الرد على إعلانات واتساب وفيسبوك والتعليقات').state,'none');
 const promo=by(m,'إرسال الرسائل الدعائية للمرضى');assert.equal(promo.mode,'manual');assert.equal(promo.state,'none');
 // the system fills in what it can see
 await db.exec(`update clinic_reception.appointments set confirmed_at=now() where created_at<now()-interval '1 day';insert into clinic_reception.doctor_sessions values('${u(50)}','${u(61)}',clinic_reception.business_day(now()),'started',null);
  insert into public.patient_files(uploaded_by,uploaded_at) values('${u(1)}',now());update public.social_comments set status='replied';`);
 m=await one('select public.shift_checklist_mine() r');
 for(const t of ['التأكيد على حضور الأطباء','التأكيد على المرضى','تسجيل الأرشيف','الرد على إعلانات واتساب وفيسبوك والتعليقات'])assert.equal(by(m,t).state,'auto',t);
 // manual tick: own, today, manual only
 await assert.rejects(()=>db.query('select public.shift_checklist_tick($1,true,null)',[by(m,'تسجيل الحالات').id]),/تلقائيًا/,'auto task cannot be ticked');
 m=await one('select public.shift_checklist_tick($1,true,$2) r',[promo.id,'تم إرسال 10 رسائل']);
 assert.equal(by(m,'إرسال الرسائل الدعائية للمرضى').state,'manual');assert.equal(by(m,'إرسال الرسائل الدعائية للمرضى').note,'تم إرسال 10 رسائل');
 assert.equal((await q('select admin_id from public.shift_checklist_ticks'))[0].admin_id,u(1),'own row');
 m=await one('select public.shift_checklist_tick($1,false,null) r',[promo.id]);assert.equal(by(m,'إرسال الرسائل الدعائية للمرضى').state,'none','untick');
 await one('select public.shift_checklist_tick($1,true,null) r',[promo.id]);
 const eveId=(await q("select id from public.shift_checklist_tasks where list='evening' and mode='manual'"))[0].id;
 await assert.rejects(()=>db.query('select public.shift_checklist_tick($1,true,null)',[eveId]),/ليست في قائمتك/,'other list refused');
 await as(u(2),'');await assert.rejects(()=>db.query('select public.shift_checklist_tick($1,true,null)',[promo.id]),/ليس لديك/,'no role → refused');
 // evening: cutoff before the shift → evening list; day_closed / platforms / doctor_accounts / supplies
 await as(u(1),'customer_service');await db.exec("update public.shift_checklist_settings set evening_from='00:00'");
 m=await one('select public.shift_checklist_mine() r');assert.equal(m.list,'evening');assert.equal(m.total,8);
 assert.equal(by(m,'تقفيل اليوم').state,'none');assert.equal(by(m,'تقفيل اليوم').sub,'الوردية مفتوحة');assert.equal(by(m,'صرف المنصات').state,'none');
 assert.equal(by(m,'حساب الأطباء (يشمل التجميل والليزر)').sub,'1 من 1 أطباء لم يُطلب حسابهم');
 assert.equal(by(m,'تسجيل المستلزمات الطبية المستخدمة اليوم المحتسبة على المريض').sub,'1 زيارة ناقصة المستلزمات');
 await db.exec(`update clinic_reception.shifts set status='submitted';insert into clinic_finance.desk_payouts values('${u(50)}','${u(61)}',now());`);
 m=await one('select public.shift_checklist_mine() r');
 for(const t of ['تقفيل اليوم','صرف المنصات','حساب الأطباء (يشمل التجميل والليزر)'])assert.equal(by(m,t).state,'auto',t);
 assert.equal(by(m,'صرف المنصات').sub,'لا توجد مبالغ منصات اليوم');
 // follow-up: managers only, ≤ 14 days
 await assert.rejects(()=>db.query('select public.shift_checklist_followup(current_date,current_date)'),/صلاحية/,'reception refused');
 await as(u(9),'general_manager');
 const today=(await q("select clinic_reception.business_day(now())::text d"))[0].d;
 const f=await one('select public.shift_checklist_followup($1::date-6,$1::date) r',[today]);
 assert.equal(f.rows.length,1);assert.equal(f.rows[0].name,'استقبال تجريبي 1');assert.equal(f.rows[0].list,'evening');assert.equal(f.rows[0].total,8);
 await assert.rejects(()=>db.query('select public.shift_checklist_followup($1::date-20,$1::date)',[today]),/14 يومًا/);
 // editor: managers only; save / move / hide / settings
 await as(u(1),'reception');await assert.rejects(()=>db.query("select public.shift_checklist_admin('list','{}')"),/صلاحية/);
 await as(u(9),'super_admin');
 let a=await one(`select public.shift_checklist_admin('save','{"list":"morning","title":"مراجعة جدول الغد","mode":"manual","open":"appointments","weekdays":[0,1,2,3,4]}') r`);
 const nt=a.tasks.find(t=>t.title==='مراجعة جدول الغد');assert.equal(nt.position,8);assert.deepEqual(nt.weekdays,[0,1,2,3,4]);
 a=await one(`select public.shift_checklist_admin('move',$1) r`,[JSON.stringify({id:nt.id,dir:'up'})]);assert.equal(a.tasks.find(t=>t.id===nt.id).position,7,'moved up');
 await assert.rejects(()=>db.query(`select public.shift_checklist_admin('save','{"list":"morning","title":"تلقائي بلا مصدر","mode":"auto"}')`),/check/i,'auto needs a source');
 a=await one(`select public.shift_checklist_admin('settings','{"evening_from":"16:00"}') r`);assert.equal(a.evening_from,'16:00');
 const hid=by(m,'الرد على المرضى').id;
 a=await one(`select public.shift_checklist_admin('hide',$1) r`,[JSON.stringify({id:hid})]);assert.equal(a.tasks.find(t=>t.id===hid).hidden,true);
 await db.exec("update public.shift_checklist_settings set evening_from='00:00'");await as(u(1),'reception');
 m=await one('select public.shift_checklist_mine() r');assert.equal(m.total,7,'hidden task leaves the list');assert(!by(m,'الرد على المرضى'));
 assert.equal((await q('select count(*)::int n from public.shift_checklist_tasks'))[0].n,16,'nothing deleted');
 // grants
 for(const [fn,who,exp] of [['public.shift_checklist_mine()','anon',false],['public.shift_checklist_mine()','authenticated',true],['public.shift_checklist_eval(text,date,uuid)','authenticated',false],['public.shift_checklist_state(uuid,date,text)','authenticated',false],['public.shift_checklist_admin(text,jsonb)','anon',false]])
  assert.equal((await q(`select has_function_privilege('${who}','${fn}','execute') x`))[0].x,exp,fn+' '+who);
 assert.equal((await q("select has_table_privilege('authenticated','public.shift_checklist_ticks','select') x"))[0].x,false,'no direct table read');
 await db.exec(RB);assert.equal((await q("select to_regclass('public.shift_checklist_tasks') x"))[0].x,null,'rollback removes it');
 assert.equal((await q("select to_regprocedure('public.shift_checklist_mine()') x"))[0].x,null);
 console.log('PASS shift-checklist SQL: seed 7/8 (no beauty/laser task), cutoff decides the list, auto sources, manual tick own/today/manual only, follow-up + editor managers only, hide keeps rows, grants, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
