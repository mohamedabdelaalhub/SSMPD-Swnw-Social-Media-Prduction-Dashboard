// ci:fast
// 20261218910000 «الرسائل الدعائية» — shift checklist phase 3 (owner «موافق» 2026-12-18). PGlite on stand-in tables shaped like live,
// on top of 20261218900000: live non-training files only, one file per valid number, refusals left out (promo opt-out, consents,
// leads.do_not_contact, patient360 opt-out), daily count = ceil(numbers / 26), «...» text blocks sending, ≤ 1 message per number
// in 30 days, the day's count is a hard cap, undo own today only, opt-out sticks to the number, text = managers only, the morning
// checklist task is automatic from the sends, grants, rollback returns phase 1, live dry-run body == migration body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG1=fs.readFileSync('supabase/migrations/20261218900000_shift_checklist.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261218910000_shift_promo.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218910000_shift_promo.rollback.sql','utf8');
{const L=fs.readFileSync('tests/shift-promo-live-rollback.sql','utf8'),b=s=>s.split('\nbegin;\n')[1].split('\ncommit;')[0];
 assert.equal(L.split('-- >>> body 1 >>>\n')[1].split('\n-- <<< body 1 <<<')[0],b(MIG1),'live dry-run body 1 == phase 1 migration body');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],b(MIG),'live dry-run body == migration body');}
const u=n=>'30000000-0000-4000-8000-0000000000'+String(n).padStart(2,'0');
const pid=n=>'40000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows,one=async(s,p)=>(await q(s,p))[0].r;
 const as=async(id,roles)=>{await db.query("select set_config('test.admin',$1,false),set_config('test.roles',$2,false)",[id||'',roles||'']);};
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text);
  insert into public.admins values('${u(1)}','استقبال تجريبي 1'),('${u(2)}','استقبال تجريبي 2'),('${u(9)}','مدير تجريبي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable as $$select p = any(string_to_array(coalesce(current_setting('test.roles',true),''),','))$$;
  create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text,training boolean default false);
  insert into clinic_reception.workspaces values('${u(50)}','live',false),('${u(51)}','trial',false),('${u(52)}','live',true);
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text,opened_at timestamptz);
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,file_no text,name text,phone text,created_at timestamptz default now());
  create table clinic_reception.consents(workspace_id uuid,patient_id uuid,allowed boolean);
  create table public.leads(id uuid primary key default gen_random_uuid(),patient_id uuid,do_not_contact boolean default false);
  create table public.patient360_contacts(id uuid primary key default gen_random_uuid(),patient_id uuid,contact_consent text default 'unknown',do_not_contact boolean default false);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,opened_by uuid,opened_at timestamptz);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,status text,starts_at timestamptz,created_at timestamptz,confirmed_at timestamptz);
  create table clinic_reception.doctor_sessions(workspace_id uuid,provider_id uuid,session_date date,status text,arrived_at timestamptz);
  create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text);
  create table clinic_reception.visit_usage(order_id uuid);
  create table clinic_reception.movements(workspace_id uuid,source_id uuid,kind text);
  create function clinic_reception.visit_missing_billable(p uuid) returns jsonb language sql stable as $$select '[]'::jsonb$$;
  create table public.patient_files(id uuid primary key default gen_random_uuid(),uploaded_by uuid,uploaded_at timestamptz);
  create table clinic_finance.desk_payouts(workspace_id uuid,provider_id uuid,created_at timestamptz);
  create table clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),created_at timestamptz);
  create table public.social_comments(id text primary key,status text,commented_at timestamptz);`);
 await assert.rejects(()=>db.exec(MIG),/أولًا/,'needs phase 1');await db.exec('rollback');
 await db.exec(MIG1);await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 // 60 live files with valid numbers (fake 0100000xxxx), + same number twice, + bad number, + Arabic digits, + trial / training files
 let ins=[];for(let i=1;i<=60;i++)ins.push(`('${pid(i)}','${u(50)}',${i<=3?`'${pid(500+i)}'`:'null'},'F-${i}','ملف تجريبي ${i}','0100000${String(i).padStart(4,'0')}',now()-interval '${100-i} days')`);
 ins.push(`('${pid(61)}','${u(50)}',null,'F-61','ملف تجريبي 61','+20 100 000 0001',now())`); // same number as F-1
 ins.push(`('${pid(62)}','${u(50)}',null,'F-62','ملف تجريبي 62','123',now())`);
 ins.push(`('${pid(63)}','${u(50)}',null,'F-63','ملف تجريبي 63','٠١٠٠٠٠٠٩٩٩٩',now())`);
 ins.push(`('${pid(64)}','${u(51)}',null,'F-64','ملف تجريبي 64','01000008888',now())`,`('${pid(65)}','${u(52)}',null,'F-65','ملف تجريبي 65','01000007777',now())`);
 await db.exec(`insert into clinic_reception.patients values ${ins.join(',')};
  insert into clinic_reception.consents values('${u(50)}','${pid(4)}',false),('${u(50)}','${pid(5)}',true);
  insert into public.leads(patient_id,do_not_contact) values('${pid(501)}',true);
  insert into public.patient360_contacts(patient_id,contact_consent) values('${pid(502)}','opt_out');
  insert into public.patient360_contacts(patient_id,contact_consent) values('${pid(503)}','opt_in');
  insert into clinic_reception.visits(workspace_id,patient_id,opened_by,opened_at) values('${u(50)}','${pid(10)}','${u(1)}',now()-interval '40 days');
  insert into clinic_reception.shifts(workspace_id,cashier_id,status,opened_at) values('${u(50)}','${u(1)}','open',now()-interval '1 hour');`);
 assert.equal(await one("select public.promo_phone('+20 100 000 0001') r"),'201000000001');assert.equal(await one("select public.promo_phone('٠١٠٠٠٠٠٩٩٩٩') r"),'201000009999');
 assert.equal(await one("select public.promo_phone('123') r"),null);
 // pool: 60 + Arabic-digit file (63) − F-1/F-61 share one number (−0, one file kept) − consent F-4 − lead F-1 − p360 F-2 = 58
 const pool=await q('select file_no from public.promo_pool()');
 assert.equal(pool.length,58,'live, valid, one per number, refusals out');
 for(const f of ['F-1','F-61','F-2','F-4','F-62','F-64','F-65'])assert(!pool.some(r=>r.file_no===f),f+' left out');
 assert(pool.some(r=>r.file_no==='F-3')&&pool.some(r=>r.file_no==='F-5')&&pool.some(r=>r.file_no==='F-63'),'opt_in / allowed / Arabic digits kept');
 // reception: today's list = ceil(58/26) = 3, text still has «...» → read-only
 await as(u(1),'reception');
 let t=await one('select public.promo_today() r');
 assert.equal(t.base,58);assert.equal(t.n,3);assert.equal(t.sent,0);assert.equal(t.ready,false);assert.equal(t.rows.length,3);assert.equal(t.manager,false);
 assert.deepEqual(t.rows.map(r=>r.file_no),['F-3','F-5','F-6'],'never-messaged, oldest files first');
 assert.match(t.rows[0].phone,/^201[0-9]{9}$/);assert.match(t.text,/مركز عيادات سونو التخصصية/);
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[t.rows[0].id,'sent']),/لم يكتمل/,'«...» text blocks sending');
 await assert.rejects(()=>db.query(`select public.promo_admin('text','{"text":"نص جديد للعرض الشهري"}')`),/صلاحية/,'reception cannot edit the text');
 await as(u(2),'');await assert.rejects(()=>db.query('select public.promo_today()'),/الاستقبال/,'no role refused');
 await as(u(9),'general_manager');
 let a=await one(`select public.promo_admin('text','{"text":"مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر على كشف الجلدية. للحجز ردّ على هذه الرسالة."}') r`);
 assert.equal(a.ready,true);assert.equal(a.n,3);assert.equal(a.optouts,0);
 await assert.rejects(()=>db.query(`select public.promo_admin('text','{"text":"قصير"}')`),/10/);
 // the morning task is automatic now
 await as(u(1),'reception');await db.exec("update public.shift_checklist_settings set evening_from='23:59'");
 const task=async()=>(await one('select public.shift_checklist_mine() r')).tasks.find(k=>k.title==='إرسال الرسائل الدعائية للمرضى');
 let k=await task();assert.equal(k.mode,'auto');assert.equal(k.open,'promo');assert.equal(k.state,'none');assert.equal(k.sub,'0 من 3 رسالة اليوم');
 // send: once per number in 30 days, the day's count is a cap
 t=await one('select public.promo_mark($1,$2) r',[pid(3),'sent']);assert.equal(t.sent,1);
 const r3=t.rows.find(r=>r.id===pid(3));assert.equal(r3.sent,true);assert.equal(r3.mine,true);assert.equal(t.rows.length,3,'sent row stays, list refills to the count');
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(3),'sent']),/30 يومًا/,'same number twice refused');
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(61),'sent']),/ليس في قائمة/,'other file of a refused number');
 await as(u(2),'customer_service');
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(3),'undo']),/لا يوجد إرسال لك/,'cannot undo another employee');
 await one('select public.promo_mark($1,$2) r',[pid(5),'sent']);t=await one('select public.promo_mark($1,$2) r',[pid(6),'sent']);
 assert.equal(t.sent,3);assert.equal(t.rows.length,3);assert(t.rows.every(r=>r.sent));
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(7),'sent']),/اكتملت/,'daily count is a cap');
 await as(u(1),'reception');k=await task();assert.equal(k.state,'auto');assert.equal(k.sub,'3 من 3 رسالة اليوم');
 t=await one('select public.promo_mark($1,$2) r',[pid(3),'undo']);assert.equal(t.sent,2);assert(!t.rows.some(r=>r.id===pid(3)&&r.sent));
 // opt-out sticks to the number (F-1 and F-61 share it — F-61 already out via the lead; F-7 now)
 t=await one('select public.promo_mark($1,$2) r',[pid(7),'optout']);assert.equal(t.base,57);
 await one('select public.promo_mark($1,$2) r',[pid(7),'optout']);assert.equal((await q('select count(*)::int n from public.promo_optouts'))[0].n,1,'idempotent');
 assert.match((await q('select phone_key from public.promo_optouts'))[0].phone_key,/^[0-9a-f]{32}$/,'md5 only, no number stored');
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(7),'sent']),/ليس في قائمة/);
 await assert.rejects(()=>db.query('select public.promo_mark($1,$2)',[pid(64),'optout']),/غير موجود/,'trial file refused');
 // managers can point another task at promo
 await as(u(9),'super_admin');
 a=await one(`select public.shift_checklist_admin('save','{"list":"evening","title":"متابعة الرسائل","mode":"auto","source":"promo","open":"promo"}') r`);
 assert(a.tasks.some(x=>x.source==='promo'&&x.title==='متابعة الرسائل'));
 // grants
 for(const [fn,who,exp] of [['public.promo_today()','anon',false],['public.promo_today()','authenticated',true],['public.promo_mark(uuid,text)','authenticated',true],['public.promo_admin(text,jsonb)','anon',false],
   ['public.promo_pool()','authenticated',false],['public.promo_counts(date)','authenticated',false],['public.promo_phone(text)','authenticated',false],['public.shift_checklist_eval(text,date,uuid)','authenticated',false],['public.shift_checklist_eval_p1(text,date,uuid)','authenticated',false]])
  assert.equal((await q(`select has_function_privilege('${who}','${fn}','execute') x`))[0].x,exp,fn+' '+who);
 assert.equal((await q("select has_table_privilege('authenticated','public.promo_sends','select') x"))[0].x,false,'no direct table read');
 // rollback → phase 1 as it was
 await db.exec(RB);assert.equal((await q("select to_regclass('public.promo_sends') x"))[0].x,null);
 assert.equal((await q("select count(*)::int n from public.shift_checklist_tasks where source='promo' or open_target='promo'"))[0].n,0);
 await as(u(1),'reception');k=await task();assert.equal(k.mode,'manual','task manual again');
 assert.equal((await q("select to_regprocedure('public.shift_checklist_eval_p1(text,date,uuid)') x"))[0].x,null,'phase 1 eval back under its name');
 console.log('PASS shift-promo SQL: pool (live, valid, one per number, refusals out), count ceil(n/26), «...» blocks, ≤1 per number in 30 days, daily cap, undo own, opt-out by number (md5), text managers only, checklist task automatic, grants, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
