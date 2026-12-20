// ci:fast
// 20261220030000 batch 5b (HR money items) — «للمراجعة النهاردة» lists pending salary items, pay rules, early returns from approved leave,
// final-settlement sheets ready for the finance review and proposed commitment deductions, each with its EXISTING RPC and the SAME visibility
// as that RPC. PGlite over stand-ins shaped like the live tables (claims + role authenticated, no USAGE on the private schemas): visibility per
// role (super / GM / HR access / FM / accountant / employee / page / supervisor), mine (maker, sheet preparer, the employee; a super admin may
// decide his own early return), approve_blocked (replaced rule no longer approved, overlapping approved rule, unresolved custody, no published
// settlement text, no day value), amounts (item, settlement net, days × day value), over the monthly cap, the live dry-run file runs here as
// written (every check true), decide payloads, re-run refused, a broken part drops itself only, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220030000_inbox_hr_5b.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220030000_inbox_hr_5b.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-hr-5b-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');const PA=U(51),PB=U(52),PC=U(53);
// 7 = an HR-access employee, 8 = employee B (manager), 9 = employee A himself
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin',7:'designer',8:'designer',9:'designer'};
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_people;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true,has_hr_access boolean default false);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role,has_hr_access) values('${U(n)}','${U(900+ +n)}','${r}${n}','${r}',${n==='7'});`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function public.is_super() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
  create function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')$$;
  create function clinic_finance.require_access(p_action text) returns uuid language plpgsql security definer as $$begin if not clinic_finance.allowed(p_action) then raise exception 'denied';end if;return public.my_admin_id();end$$;
  -- the base inbox (its own gate: the page manager sees nothing)
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null or public.has_role('page_manager') then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create table clinic_people.people(id uuid primary key default gen_random_uuid(),admin_id uuid unique,full_name text,department text default '',status text default 'active',created_at timestamptz default now());
  insert into clinic_people.people(id,admin_id,full_name,department,created_at) values('${PA}','${U(9)}','موظف أ','التمريض','2026-01-01'),('${PB}','${U(8)}','موظف ب','الاستقبال','2026-01-02'),('${PC}',null,'موظف ج','','2026-01-03');
  create table clinic_people.requests(id uuid primary key default gen_random_uuid(),person_id uuid not null,kind text not null,leave_type text,from_date date not null,to_date date not null,
    units numeric not null,note text not null,notice_reason text,status text not null default 'pending',created_by uuid not null,created_at timestamptz not null default now(),
    return_date date,return_units_back numeric,return_reason text,return_status text check(return_status in ('pending','approved','rejected')),return_by uuid,return_at timestamptz,
    return_reviewed_by uuid,return_review_note text,check((leave_type is not null)=(kind='leave')));
  create table clinic_people.pay_adjustments(id uuid primary key default gen_random_uuid(),person_id uuid not null,month date not null check(month=date_trunc('month',month)::date),
    kind text not null check(kind in ('bonus','deduction','commission')),amount numeric(14,2) not null check(amount>0),reference text not null unique,note text not null check(length(trim(note))>=3),
    status text not null default 'pending',created_by uuid not null,reviewed_by uuid,review_note text);
  create table clinic_people.pay_rules(id uuid primary key default gen_random_uuid(),person_id uuid not null,valid_from date not null,valid_to date not null,late_grace int not null default 0,
    late_minute numeric not null default 0,absence_day numeric not null default 0,overtime_hour numeric not null default 0,note text not null,status text not null default 'pending',
    created_by uuid not null,reviewed_by uuid,review_note text,supersedes uuid,guaranteed_minimum boolean not null default false,check(valid_to>=valid_from));
  create table clinic_people.offboarding_templates(id uuid primary key default gen_random_uuid(),kind text,status text);insert into clinic_people.offboarding_templates(kind,status) values('settlement','published');
  create table clinic_people.offboarding_cases(id uuid primary key default gen_random_uuid(),person_id uuid not null,last_day date not null,reason text not null,reason_note text not null default '',
    status text not null default 'requested',sheet_by uuid,sheet_at timestamptz,return_note text not null default '',approved_by uuid,revision int not null default 1,created_by uuid not null,created_at timestamptz not null default now());
  create unique index offboarding_cases_one_open on clinic_people.offboarding_cases(person_id) where status not in ('completed','cancelled');
  create table clinic_people.offboarding_lines(id uuid primary key default gen_random_uuid(),case_id uuid,kind text,amount numeric default 0,resolution text default 'counted');
  create function clinic_people.offboarding_net(p_case uuid) returns jsonb language sql stable security definer as $$
   select jsonb_build_object('to_him',t.to_him,'on_him',t.on_him,'net',t.to_him-t.on_him) from (select coalesce(sum(amount) filter(where kind='due_to_him'),0) to_him,
     coalesce(sum(amount) filter(where kind='due_on_him' or (kind='custody' and resolution='deducted')),0) on_him from clinic_people.offboarding_lines where case_id=p_case) t$$;
  create table public.staff_commitment_settings(id boolean primary key default true,deduction_cap_days numeric);insert into public.staff_commitment_settings values(true,2);
  create table public.staff_commitment_events(id uuid primary key default gen_random_uuid(),person_id uuid not null,admin_id uuid not null,dept text not null,quarter_start date not null,
    streak_start date not null,from_day date not null,to_day date not null,work_days int not null check(work_days>=3),occurrence int not null,kind text not null,action text not null,
    days numeric not null default 0,status text not null,decided_by uuid,decision_note text,amount numeric,over_cap boolean not null default false,pay_adjustment_id uuid,created_at timestamptz not null default now(),
    check((action='deduction' and status in ('proposed','approved','rejected','cancelled')) or action<>'deduction'));
  -- the HR permission functions (shape of the live ones)
  create function clinic_people.manage() returns boolean language sql stable security definer as $$
   select exists(select 1 from public.admins where id=public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager')))$$;
  create function clinic_people.visible(p_person uuid) returns boolean language sql stable security definer as $$select clinic_people.manage()$$;
  create function public.staff_targets_can_manage() returns boolean language sql stable security definer as $$select public.my_admin_id() is not null and clinic_people.manage()$$;
  create function public.staff_day_deduction_value(p_person uuid,p_month date) returns numeric language sql stable security definer as $$
   select r.absence_day from clinic_people.pay_rules r where r.person_id=p_person and r.status='approved' and date_trunc('month',p_month)::date>=r.valid_from
     and (date_trunc('month',p_month)+interval '1 month'-interval '1 day')::date<=r.valid_to order by r.valid_from desc limit 1$$;
  -- stand-ins for the decide RPCs (live file): same arguments, the live gates and refusals
  create function public.hr_payroll_command(p_action text,p_payload jsonb) returns uuid language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();v uuid:=(p_payload->>'id')::uuid;r clinic_people.pay_rules;o clinic_people.pay_rules;a clinic_people.pay_adjustments;begin
    if not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية';end if;
    if coalesce(p_payload->>'decision','') not in ('approved','rejected') or length(trim(coalesce(p_payload->>'review_note','')))<3 then raise exception 'اكتب القرار وسببه';end if;
    if p_action='rule_review' then
      select * into r from clinic_people.pay_rules where id=v;if not found or r.status<>'pending' or r.created_by=me then raise exception 'تحتاج قاعدة معلقة ومراجعًا آخر';end if;
      if p_payload->>'decision'='approved' and r.supersedes is not null then select * into o from clinic_people.pay_rules where id=r.supersedes;
        if not found or o.status<>'approved' or o.person_id<>r.person_id then raise exception 'القاعدة المستبدلة لم تعد معتمدة';end if;
        if r.valid_from<=o.valid_from then update clinic_people.pay_rules set status='superseded' where id=o.id;else update clinic_people.pay_rules set valid_to=least(o.valid_to,r.valid_from-1) where id=o.id;end if;end if;
      if p_payload->>'decision'='approved' and exists(select 1 from clinic_people.pay_rules where person_id=r.person_id and status='approved' and daterange(valid_from,valid_to,'[]')&&daterange(r.valid_from,r.valid_to,'[]')) then raise exception 'توجد قواعد أجر متداخلة';end if;
      update clinic_people.pay_rules set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=v;
    elsif p_action='adjustment_review' then
      select * into a from clinic_people.pay_adjustments where id=v;if not found or a.status<>'pending' or a.created_by=me then raise exception 'تحتاج بندًا معلقًا ومراجعًا آخر وسبب القرار';end if;
      update clinic_people.pay_adjustments set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=v;
    else raise exception 'action';end if;return v;end$f$;
  create function public.hr_leave_return(p_action text,p_payload jsonb default '{}') returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();sup boolean:=public.is_super();r clinic_people.requests;n text:=btrim(coalesce(p_payload->>'note',''));begin
    if not clinic_people.manage() then raise exception 'قطع الإجازة للموارد البشرية';end if;
    select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid;if not found or r.kind<>'leave' then raise exception 'الإجازة مش موجودة';end if;
    if p_action<>'review' or r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني';end if;
    if r.return_by=me and not sup then raise exception 'طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده';end if;
    if p_payload->>'decision' not in ('approved','rejected') then raise exception 'اختار';end if;
    if p_payload->>'decision'='rejected' and length(n)<3 then raise exception 'اكتب سبب الرفض';end if;
    if p_payload->>'decision'='approved' then update clinic_people.requests set to_date=r.return_date-1,units=units-r.return_units_back,return_status='approved',return_reviewed_by=me where id=r.id;
    else update clinic_people.requests set return_status='rejected',return_reviewed_by=me,return_review_note=n where id=r.id;end if;return '{}'::jsonb;end$f$;
  create function public.hr_offboarding_command(p_action text,p_payload jsonb) returns uuid language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();c clinic_people.offboarding_cases;begin
    select * into c from clinic_people.offboarding_cases where id=(p_payload->>'id')::uuid;
    if p_action='return_sheet' then perform clinic_finance.require_access('review');if c.status<>'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد';end if;
      if length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'اكتب سبب إعادة الكشف';end if;
      update clinic_people.offboarding_cases set status='requested',return_note=trim(p_payload->>'note'),sheet_by=null,sheet_at=null,revision=revision+1 where id=c.id;
    elsif p_action='approve' then perform clinic_finance.require_access('review');if c.status<>'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد';end if;
      if c.revision<>coalesce((p_payload->>'revision')::int,0) then raise exception 'الكشف تغير';end if;
      if me=c.created_by or me=c.sheet_by then raise exception 'لا يعتمد المخالصة من فتح الإجراء أو أعدّ الكشف';end if;
      if exists(select 1 from clinic_people.offboarding_lines where case_id=c.id and resolution='pending') then raise exception 'عالج كل العهد';end if;
      if not exists(select 1 from clinic_people.offboarding_templates where kind='settlement' and status='published') then raise exception 'لا يوجد نص منشور للمخالصة';end if;
      update clinic_people.offboarding_cases set status='approved',approved_by=me,revision=revision+1 where id=c.id;
    else raise exception 'action';end if;return c.id;end$f$;
  create function public.staff_commitment_decide(p_event uuid,p_action text,p_payload jsonb default '{}') returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();e public.staff_commitment_events;n text:=btrim(coalesce(p_payload->>'note',''));val numeric;cap numeric;used numeric;adj uuid;begin
    if me is null or not public.staff_targets_can_manage() then raise exception 'القرار للمالك';end if;
    select * into e from public.staff_commitment_events where id=p_event;if e.id is null then raise exception 'الحالة دي مش موجودة';end if;
    if e.admin_id=me then raise exception 'مينفعش تقرر في حالة بتاعتك';end if;
    if e.action<>'deduction' or e.status<>'proposed' then raise exception 'الخصم ده مش مستني قرار';end if;
    if p_action='reject' then if length(n)<3 then raise exception 'اكتب سبب الرفض';end if;update public.staff_commitment_events set status='rejected',decided_by=me,decision_note=n where id=e.id;
    elsif p_action='approve' then val:=public.staff_day_deduction_value(e.person_id,e.to_day);if coalesce(val,0)<=0 then raise exception 'الموظف مالوش قيمة يوم غياب';end if;
      select deduction_cap_days into cap from public.staff_commitment_settings where id;
      select coalesce(sum(o.days),0) into used from public.staff_commitment_events o where o.person_id=e.person_id and o.status='approved' and date_trunc('month',o.to_day)=date_trunc('month',e.to_day);
      if cap is not null and used+e.days>cap and coalesce((p_payload->>'confirm_over_cap')::boolean,false) is not true then raise exception 'CAP: سقف الخصم';end if;
      insert into clinic_people.pay_adjustments(person_id,month,kind,amount,reference,note,created_by) values(e.person_id,date_trunc('month',e.to_day)::date,'deduction',round(e.days*val,2),'COMMIT-'||e.id,'خصم الالتزام',me) returning id into adj;
      update public.staff_commitment_events set status='approved',decided_by=me,amount=round(e.days*val,2),pay_adjustment_id=adj where id=e.id;
    else raise exception 'action';end if;return '{}'::jsonb;end$f$;
  revoke all on function public.hr_payroll_command(text,jsonb),public.hr_leave_return(text,jsonb),public.hr_offboarding_command(text,jsonb),public.staff_commitment_decide(uuid,text,jsonb) from public;
  grant execute on function public.hr_payroll_command(text,jsonb),public.hr_leave_return(text,jsonb),public.hr_offboarding_command(text,jsonb),public.staff_commitment_decide(uuid,text,jsonb) to authenticated;
  revoke all on schema clinic_finance from public, authenticated;revoke all on schema clinic_people from public, authenticated;
  -- rows
  insert into clinic_people.pay_adjustments(id,person_id,month,kind,amount,reference,note,status,created_by) values
    ('${U(101)}','${PA}','2027-01-01','bonus',500,'BON-1','تميز في الشغل','pending','${U(7)}'),('${U(102)}','${PC}','2027-01-01','deduction',100,'DED-1','تلفيات في العهدة','pending','${U(1)}'),
    ('${U(103)}','${PC}','2027-01-01','bonus',50,'BON-2','قديم معتمد','approved','${U(1)}');
  insert into clinic_people.pay_rules(id,person_id,valid_from,valid_to,late_grace,late_minute,absence_day,overtime_hour,note,status,created_by,supersedes) values
    ('${U(200)}','${PA}','2027-01-01','2027-12-31',10,2,300,50,'القاعدة الحالية','approved','${U(1)}',null),
    ('${U(209)}','${PC}','2027-01-01','2027-12-31',0,1,200,40,'قاعدة مرفوضة','rejected','${U(1)}',null),
    ('${U(201)}','${PC}','2028-01-01','2028-12-31',0,1,200,40,'قاعدة جديدة','pending','${U(7)}',null),
    ('${U(202)}','${PA}','2027-06-01','2027-12-31',0,1,250,40,'متداخلة','pending','${U(1)}',null),
    ('${U(203)}','${PA}','2027-07-01','2027-12-31',5,2,320,55,'بديلة','pending','${U(1)}','${U(200)}'),
    ('${U(204)}','${PC}','2027-03-01','2027-12-31',0,1,210,40,'بديلة لمرفوضة','pending','${U(1)}','${U(209)}');
  insert into clinic_people.requests(id,person_id,kind,leave_type,from_date,to_date,units,note,status,created_by,return_date,return_units_back,return_reason,return_status,return_by,return_at) values
    ('${U(301)}','${PA}','leave','annual','2027-02-01','2027-02-10',10,'سفر','approved','${U(1)}','2027-02-05',6,'احتياج الوردية','pending','${U(7)}',now()),
    ('${U(302)}','${PC}','leave','annual','2027-03-01','2027-03-05',5,'ظرف','approved','${U(1)}','2027-03-03',3,'رجع بدري','pending','${U(1)}',now()),
    ('${U(303)}','${PC}','leave','annual','2027-04-01','2027-04-05',5,'بلا رجوع','approved','${U(1)}',null,null,null,null,null,null);
  insert into clinic_people.offboarding_cases(id,person_id,last_day,reason,reason_note,status,sheet_by,sheet_at,revision,created_by) values
    ('${U(401)}','${PC}','2027-01-31','resignation','استقالة','sheet_ready','${U(7)}',now(),3,'${U(7)}'),
    ('${U(402)}','${PB}','2027-01-31','termination','','sheet_ready','${U(1)}',now(),1,'${U(1)}');
  insert into clinic_people.offboarding_lines(case_id,kind,amount,resolution) values('${U(401)}','due_to_him',1000,'counted'),('${U(401)}','due_on_him',200,'counted'),('${U(402)}','custody',0,'pending');
  insert into public.staff_commitment_events(id,person_id,admin_id,dept,quarter_start,streak_start,from_day,to_day,work_days,occurrence,kind,action,days,status,created_at) values
    ('${U(500)}','${PA}','${U(9)}','nursing','2027-01-01','2027-01-03','2027-01-03','2027-01-05',3,1,'streak','deduction',1,'approved','2027-01-06'),
    ('${U(501)}','${PA}','${U(9)}','nursing','2027-01-01','2027-01-10','2027-01-10','2027-01-15',5,2,'week','deduction',2,'proposed','2027-01-16'),
    ('${U(502)}','${PB}','${U(8)}','reception','2027-01-01','2027-01-10','2027-01-10','2027-01-12',3,1,'streak','deduction',1,'proposed','2027-01-13'),
    ('${U(503)}','${PB}','${U(8)}','reception','2027-01-01','2027-01-20','2027-01-20','2027-01-22',3,2,'streak','verbal_warning',0,'pending','2027-01-23');`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
async function call(db,n,sql,params){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 try{await db.query(sql,params);}finally{await db.exec('reset role');}}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id),ids=(v,s)=>by(v,s).map(e=>e.id).sort();
const SRC=['hr_pay_adjustment','hr_pay_rule','hr_leave_return','hr_offboarding','staff_commit'],mine=v=>(v.requests||[]).filter(e=>SRC.includes(e.source));
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));
  for(const c of ['00','01','02','03','04','05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  const d10=rows.find(r=>r.chk.startsWith('10 ')).detail;
  assert.match(d10,/hr_pay_rule approved/);assert.match(d10,/hr_offboarding returned/);assert.match(d10,/staff_commit rejected/);assert.match(d10,/decided 5/);
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_hr5b()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,6);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // super admin: everything; his own early return would be his to approve (not mine)
 const sa=await as(db,6);
 assert.deepEqual(ids(sa,'hr_pay_adjustment'),[U(101),U(102)],'approved item hidden');
 const a1=find(sa,U(101));assert.equal(+a1.amount,500);assert.equal(a1.kind,'bonus');assert.equal(a1.month,'2027-01-01');assert.equal(a1.reference,'BON-1');assert.equal(a1.rpc,'hr_payroll_command');assert.equal(a1.action,'adjustment_review');
 assert.equal(a1.person,'موظف أ');assert.equal(a1.reason,'تميز في الشغل');assert.equal(a1.mine,false);assert.equal(a1.note_required,true);
 assert.deepEqual(ids(sa,'hr_pay_rule'),[U(201),U(202),U(203),U(204)]);
 const r3=find(sa,U(203));assert.equal(r3.kind,'replace');assert.equal(r3.approve_blocked,null,'the replacement ends the old rule');assert.equal(+r3.absence_day,320);assert.equal(+r3.late_grace,5);assert.equal(r3.amount,null);assert.equal(r3.action,'rule_review');
 assert.match(find(sa,U(202)).approve_blocked,/متداخلة/);assert.match(find(sa,U(204)).approve_blocked,/لم تعد معتمدة/);assert.equal(find(sa,U(201)).approve_blocked,null);assert.equal(find(sa,U(201)).kind,'new');
 assert.deepEqual(ids(sa,'hr_leave_return'),[U(301),U(302)],'leave without a return hidden');
 const l1=find(sa,U(301));assert.equal(l1.rpc,'hr_leave_return');assert.equal(l1.action,'review');assert.equal(l1.return_date,'2027-02-05');assert.equal(+l1.units_back,6);assert.equal(l1.reason,'احتياج الوردية');assert.equal(l1.kind,'annual');
 assert.deepEqual(ids(sa,'hr_offboarding'),[U(401),U(402)]);
 const o1=find(sa,U(401));assert.equal(+o1.amount,800);assert.equal(+o1.to_him,1000);assert.equal(+o1.on_him,200);assert.equal(o1.revision,3);assert.equal(o1.rpc,'hr_offboarding_command');assert.equal(o1.action,'approve');assert.equal(o1.approve_blocked,null);
 assert.match(find(sa,U(402)).approve_blocked,/عالج كل العهد/);
 assert.deepEqual(ids(sa,'staff_commit'),[U(501),U(502)],'approved deduction and warnings hidden');
 const e1=find(sa,U(501));assert.equal(+e1.amount,600,'2 days × 300');assert.equal(e1.over_cap,true,'1 approved + 2 > cap 2');assert.equal(e1.rpc,'staff_commitment_decide');assert.equal(e1.approve_blocked,null);assert.equal(+e1.work_days,5);assert.equal(e1.by,'الحساب التلقائي للالتزام');
 const e2=find(sa,U(502));assert.equal(e2.amount,null);assert.equal(e2.over_cap,false);assert.match(e2.approve_blocked,/قيمة يوم غياب/);
 assert.equal(mine(sa).length,12);assert.equal(sa.requests.length-old.requests.length,12);assert.equal(sa.counts.requests,old.counts.requests+12,'super: none mine');
 // HR access (not finance review): no settlement; his own item / rule / early return are mine
 const hr=await as(db,7);assert.equal(by(hr,'hr_offboarding').length,0,'settlement is the finance review');
 assert.equal(find(hr,U(101)).mine,true);assert.equal(find(hr,U(201)).mine,true);assert.equal(find(hr,U(301)).mine,true,'his own early return');assert.equal(find(hr,U(302)).mine,false);
 assert.deepEqual(ids(hr,'staff_commit'),[U(501),U(502)]);assert.equal(mine(hr).length,10);assert.equal(hr.counts.requests,old.counts.requests+7);
 // the financial manager: the settlement only (the one he prepared is mine)
 const fm=await as(db,1);assert.deepEqual(mine(fm).map(e=>e.id).sort(),[U(401),U(402)]);assert.equal(find(fm,U(401)).mine,false);assert.equal(find(fm,U(402)).mine,true);
 // the employee himself sees none of his items; GM like the super admin
 for(const n of [9,8]){const v=await as(db,n);assert.equal(mine(v).length,0,'employee '+n+' sees none');}
 const gm=await as(db,2);assert.equal(mine(gm).length,12);
 for(const n of [3,4,5]){const v=await as(db,n);assert.equal(mine(v).length,0,ROLES[n]+' sees none');}
 // the buttons' payloads decide through the existing RPCs
 await call(db,7,`select public.hr_payroll_command('adjustment_review',$1::jsonb)`,[JSON.stringify({id:U(102),decision:'approved',review_note:'مطابق للمحضر'})]);
 await call(db,7,`select public.hr_payroll_command('rule_review',$1::jsonb)`,[JSON.stringify({id:U(203),decision:'approved',review_note:'القاعدة الجديدة'})]);
 assert.equal((await db.query(`select valid_to::text v from clinic_people.pay_rules where id='${U(200)}'`)).rows[0].v,'2027-06-30','old rule shortened');
 await call(db,7,`select public.hr_leave_return('review',$1::jsonb)`,[JSON.stringify({id:U(302),decision:'rejected',note:'مش محتاجينه'})]);
 await call(db,7,`select public.staff_commitment_decide($1::uuid,'approve',$2::jsonb)`,[U(501),JSON.stringify({note:'راجعت الحالات',confirm_over_cap:true})]);
 await call(db,1,`select public.hr_offboarding_command('approve',$1::jsonb)`,[JSON.stringify({id:U(401),revision:3})]);
 await call(db,1,`select public.hr_offboarding_command('return_sheet',$1::jsonb)`,[JSON.stringify({id:U(402),note:'ناقص تسليم العهدة'})]).catch(()=>{throw new Error('return own sheet');});
 await assert.rejects(()=>call(db,7,`select public.hr_payroll_command('adjustment_review',$1::jsonb)`,[JSON.stringify({id:U(101),decision:'approved',review_note:'تمام كده'})]),/مراجعًا آخر/,'maker cannot decide');
 const af=await as(db,6);for(const id of [U(102),U(203),U(302),U(501),U(401),U(402)])assert.equal(find(af,id),undefined,'decided row leaves the list');
 const ded=by(af,'hr_pay_adjustment').find(e=>/^COMMIT-/.test(e.reference));assert.ok(ded,'the approved deduction now waits as a salary item');assert.equal(+ded.amount,600);assert.equal(ded.kind,'deduction');
 assert.match(find(af,U(202)).approve_blocked,/متداخلة/,'still overlapping the shortened rule');
 // no published settlement text → blocked
 await db.exec(`update clinic_people.offboarding_templates set status='draft';update clinic_people.offboarding_cases set status='sheet_ready',sheet_by='${U(7)}' where id='${U(402)}';delete from clinic_people.offboarding_lines where case_id='${U(402)}'`);
 assert.match(find(await as(db,6),U(402)).approve_blocked,/نص منشور/);
 // a broken part drops itself only
 await db.exec('drop table public.staff_commitment_events cascade');const br=await as(db,6);assert.equal(by(br,'staff_commit').length,0);assert.ok(by(br,'hr_pay_rule').length>0,'others stay');
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a")).rows[0].a,true);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.inbox5b_block(text,uuid)') x")).rows[0].x,null);
 await db.close();
 console.log('PASS inbox HR 5b SQL: live file all true on stand-ins, five HR money sources per RPC gate (super / GM / HR access / FM / accountant / employee / page / supervisor), amounts (item, settlement net, days × day value), over cap, mine, blocks (replaced rule, overlap, custody, settlement text, day value), decide payloads (deduction → salary item), re-run refused, broken part isolated, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
