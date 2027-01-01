// ci:fast
// 20261220020000 batch 5a (HR) — «للمراجعة النهاردة» lists pending HR requests, external missions (and their travel hours), attendance waiting
// for review (manual lines one by one, imported files as one row), overtime and shift swaps waiting for the HR decision, each with its EXISTING
// RPC and the SAME visibility as that RPC. PGlite over stand-ins shaped like the live tables (claims + role authenticated, no USAGE on the
// private schemas): visibility per role (super / GM / HR access / direct manager / the employee / FM / page / supervisor), mine (maker or the
// employee himself), approve_blocked (overlapping approved leave, out-of-rule or over-balance leave for a non-owner reviewer, swap conflict / no
// credit day / schedule changed, overtime tied to a task), no amount, the live dry-run file runs here as written (every check true), re-run
// refused, a broken part drops itself only, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220020000_inbox_hr_5a.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220020000_inbox_hr_5a.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-hr-5a-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');const PA=U(51),PB=U(52),PC=U(53);
// 7 = an HR-access employee, 8 = the direct manager of A, 9 = employee A himself
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin',7:'designer',8:'designer',9:'designer'};
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_people;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true,has_hr_access boolean default false);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role,has_hr_access) values('${U(n)}','${U(900+ +n)}','${r}${n}','${r}',${n==='7'});`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  -- the base inbox (its own gate: the page manager sees nothing)
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null or public.has_role('page_manager') then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create table public.tasks(id uuid primary key,title text);insert into public.tasks values('${U(77)}','تجهيز حملة');
  create table clinic_people.people(id uuid primary key default gen_random_uuid(),admin_id uuid unique,full_name text,department text default '',manager_id uuid,status text default 'active',created_at timestamptz default now());
  insert into clinic_people.people(id,admin_id,full_name,department,manager_id,created_at) values('${PB}','${U(8)}','مدير القسم','التمريض',null,'2026-01-01'),
    ('${PA}','${U(9)}','موظف أ','التمريض','${PB}','2026-01-02'),('${PC}',null,'موظف ج','',null,'2026-01-03');
  create table clinic_people.requests(id uuid primary key default gen_random_uuid(),person_id uuid not null,kind text not null,leave_type text,from_date date not null,to_date date not null,
    units numeric not null,note text not null,status text not null default 'pending',created_by uuid not null,created_at timestamptz not null default now(),reviewed_by uuid,review_note text,
    rule_breaks text[] not null default '{}',certificate_url text,certificate_at timestamptz,place text,from_time time,to_time time,travel_minutes int,travel_status text,travel_note text,
    check((leave_type is not null)=(kind='leave')),check((from_time is null)=(to_time is null)),check((travel_minutes is null)=(travel_status is null)),
    check(kind='mission' or (place is null and travel_minutes is null)));
  create table clinic_people.imports(id uuid primary key default gen_random_uuid(),checksum text not null unique,filename text not null,rows_count int not null,created_by uuid not null,created_at timestamptz not null default now());
  create table clinic_people.attendance(id uuid primary key default gen_random_uuid(),person_id uuid not null,day date not null,scheduled_start timestamptz not null,scheduled_end timestamptz not null,
    actual_start timestamptz,actual_end timestamptz,note text not null default '',status text not null default 'pending',created_by uuid not null,reviewed_by uuid,review_note text,source_import_id uuid,unique(person_id,day));
  create table clinic_people.overtime_requests(id uuid primary key default gen_random_uuid(),person_id uuid not null,day date not null,minutes int not null check(minutes between 5 and 720),
    reason text not null check(length(trim(reason))>=3),task_id uuid,status text not null default 'pending',review_note text,created_by uuid not null,created_at timestamptz not null default now(),reviewed_by uuid);
  create table clinic_people.shift_swaps(id uuid primary key default gen_random_uuid(),kind text not null check(kind in ('same_day','cross_day','credit_use')),requester_id uuid not null,partner_id uuid,
    day_a date not null,day_b date,note text not null default '',status text not null default 'pending_partner',created_by uuid not null,created_at timestamptz not null default now(),
    partner_by uuid,partner_at timestamptz,partner_note text,emergency boolean not null default false,decided_by uuid,decision_note text,
    check((kind='credit_use')=(partner_id is null)),check(partner_id is distinct from requester_id),check((kind='cross_day')=(day_b is not null)));
  -- the HR permission functions (shape of the live ones)
  create function clinic_people.manage() returns boolean language sql stable security definer as $$
   select exists(select 1 from public.admins where id=public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager')))$$;
  create function clinic_people.is_owner_level() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create function clinic_people.overtime_can_review(p_person uuid) returns boolean language sql stable security definer as $$
   select not exists(select 1 from clinic_people.people where id=p_person and admin_id=public.my_admin_id())
     and (clinic_people.manage() or exists(select 1 from clinic_people.people p join clinic_people.people m on m.id=p.manager_id where p.id=p_person and m.admin_id=public.my_admin_id()))$$;
  create function clinic_people.leave_allowance(p_year integer) returns numeric language sql stable as $$select 21::numeric$$;
  create function clinic_people.swap_conflict(s clinic_people.shift_swaps) returns boolean language sql stable security definer as $$
   select exists(select 1 from clinic_people.shift_swaps x where x.id<>s.id and x.status='approved' and x.day_a=s.day_a and s.requester_id in (x.requester_id,x.partner_id))$$;
  create function clinic_people.credit_available(p_person uuid,p_day date) returns uuid language sql stable security definer as $$select null::uuid$$;
  create function clinic_people.swap_plan(s clinic_people.shift_swaps) returns table(person_id uuid,day date) language plpgsql stable security definer as $$begin
   if s.note='جدول قديم' then raise exception 'shift template changed';end if;return query select s.requester_id,s.day_a;end$$;
  -- stand-ins for the decide RPCs (live file): same arguments, the live gates and refusals
  create function public.hr_command(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();r clinic_people.requests;a clinic_people.attendance;begin
    if not clinic_people.manage() then raise exception 'المراجعة للموارد البشرية';end if;
    if p_action='request_review' then
      select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid;
      if not found or r.status<>'pending' or r.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الطلب يحتاج مراجعًا آخر وسبب القرار';end if;
      if p_payload->>'decision'='approved' and r.kind='leave' and clinic_finance.inbox5a_block('hr_request',r.id) is not null then raise exception 'refused';end if;
      update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=r.id;
    elsif p_action='attendance_review' then
      select * into a from clinic_people.attendance where id=(p_payload->>'id')::uuid;
      if not found or a.status<>'pending' or a.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الحضور يحتاج مراجعًا آخر وسبب القرار';end if;
      update clinic_people.attendance set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=a.id;
    else raise exception 'action';end if;return '{}'::jsonb;end$f$;
  create function public.hr_payroll_command(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();i clinic_people.imports;t record;begin
    if p_action<>'attendance_import_review' or not clinic_people.manage() then raise exception 'denied';end if;
    select * into i from clinic_people.imports where id=(p_payload->>'id')::uuid;if not found or i.created_by=me then raise exception 'يلزم ملف حضور ومراجع آخر';end if;
    for t in select id from clinic_people.attendance where source_import_id=i.id and status='pending' loop
      perform public.hr_command('attendance_review',jsonb_build_object('id',t.id,'decision',p_payload->>'decision','review_note',p_payload->>'review_note'));end loop;return '{}'::jsonb;end$f$;
  create function public.hr_mission(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();r clinic_people.requests;begin
    select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid and kind='mission';if not found then raise exception 'المهمة غير موجودة';end if;
    if p_payload->>'decision' not in ('approved','rejected') or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'اختار القرار واكتب سببه';end if;
    if p_action='review' then
      if r.status<>'pending' or r.created_by=me or not clinic_people.overtime_can_review(r.person_id) then raise exception 'المراجعة للموارد البشرية أو المدير المباشر';end if;
      update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'note' where id=r.id;
    elsif p_action='travel_review' then
      if r.status<>'approved' or r.travel_status<>'pending' or not clinic_people.overtime_can_review(r.person_id) then raise exception 'travel';end if;
      update clinic_people.requests set travel_status=p_payload->>'decision' where id=r.id;
    else raise exception 'action';end if;return '{}'::jsonb;end$f$;
  create function public.hr_overtime(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();o clinic_people.overtime_requests;begin
    select * into o from clinic_people.overtime_requests where id=(p_payload->>'id')::uuid;
    if p_action<>'review' or not found or o.status<>'pending' or not clinic_people.overtime_can_review(o.person_id) then raise exception 'denied';end if;
    if not coalesce((p_payload->>'approve')::boolean,false) and length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'note';end if;
    update clinic_people.overtime_requests set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end,reviewed_by=me,review_note=p_payload->>'note' where id=o.id;return '{}'::jsonb;end$f$;
  create function public.hr_shift_swap_command(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare me uuid:=public.my_admin_id();s clinic_people.shift_swaps;begin
    select * into s from clinic_people.shift_swaps where id=(p_payload->>'id')::uuid;
    if p_action not in ('approve','reject') or not found or s.status<>'pending_manager' or not clinic_people.manage() or me in (s.created_by,s.partner_by) then raise exception 'denied';end if;
    if length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'note';end if;
    update clinic_people.shift_swaps set status=case when p_action='approve' then 'approved' else 'rejected' end,decided_by=me,decision_note=p_payload->>'note' where id=s.id;return '{}'::jsonb;end$f$;
  revoke all on function public.hr_command(text,jsonb),public.hr_payroll_command(text,jsonb),public.hr_mission(text,jsonb),public.hr_overtime(text,jsonb),public.hr_shift_swap_command(text,jsonb) from public;
  grant execute on function public.hr_command(text,jsonb),public.hr_payroll_command(text,jsonb),public.hr_mission(text,jsonb),public.hr_overtime(text,jsonb),public.hr_shift_swap_command(text,jsonb) to authenticated;
  revoke all on schema clinic_finance from public, authenticated;revoke all on schema clinic_people from public, authenticated;
  -- rows
  insert into clinic_people.requests(id,person_id,kind,leave_type,from_date,to_date,units,note,status,created_by,rule_breaks) values
    ('${U(101)}','${PA}','leave','annual','2027-03-01','2027-03-02',2,'سفر عائلي','pending','${U(9)}','{}'),
    ('${U(102)}','${PC}','leave','sick','2027-03-01','2027-03-01',1,'تعب مفاجئ','pending','${U(1)}','{}'),
    ('${U(103)}','${PC}','leave','annual','2027-04-01','2027-04-30',30,'إجازة طويلة','pending','${U(1)}','{}'),
    ('${U(104)}','${PC}','training',null,'2027-05-01','2027-05-01',1,'دورة مكافحة عدوى','pending','${U(1)}','{}'),
    ('${U(105)}','${PA}','leave','annual','2027-06-01','2027-06-02',2,'معتمدة','approved','${U(1)}','{}'),
    ('${U(106)}','${PA}','leave','casual','2027-06-02','2027-06-02',1,'متداخلة','pending','${U(1)}','{}');
  insert into clinic_people.requests(id,person_id,kind,from_date,to_date,units,note,status,created_by,place,from_time,to_time,travel_minutes,travel_status,travel_note) values
    ('${U(111)}','${PA}','mission','2027-07-01','2027-07-01',4,'زيارة مستشفى','pending','${U(7)}','مستشفى الشيخ زايد','09:00','13:00',null,null,null),
    ('${U(112)}','${PA}','mission','2027-07-05','2027-07-05',1,'مؤتمر','approved','${U(7)}','القاهرة',null,null,45,'pending','زحمة الطريق'),
    ('${U(113)}','${PA}','mission','2027-06-01','2027-06-01',1,'وقت الإجازة','pending','${U(1)}','الجيزة',null,null,null,null,null);
  insert into clinic_people.imports(id,checksum,filename,rows_count,created_by) values('${U(301)}','c1','بصمة-ديسمبر.xlsx',2,'${U(1)}');
  insert into clinic_people.attendance(id,person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,status,created_by,source_import_id) values
    ('${U(201)}','${PC}','2027-01-04','2027-01-04 09:00+02','2027-01-04 17:00+02','2027-01-04 09:20+02','2027-01-04 17:00+02','نسي البصمة','pending','${U(1)}',null),
    ('${U(202)}','${PA}','2027-01-05','2027-01-05 09:00+02','2027-01-05 17:00+02',null,null,'','pending','${U(1)}','${U(301)}'),
    ('${U(203)}','${PC}','2027-01-05','2027-01-05 09:00+02','2027-01-05 17:00+02','2027-01-05 09:00+02','2027-01-05 17:00+02','','pending','${U(1)}','${U(301)}'),
    ('${U(204)}','${PC}','2027-01-06','2027-01-06 09:00+02','2027-01-06 17:00+02','2027-01-06 09:00+02','2027-01-06 17:00+02','','approved','${U(1)}',null);
  insert into clinic_people.overtime_requests(id,person_id,day,minutes,reason,task_id,created_by) values
    ('${U(401)}','${PA}','2027-01-04',90,'تقفيل الوردية',null,'${U(9)}'),('${U(402)}','${PC}','2027-01-04',60,'تصوير','${U(77)}','${U(1)}');
  insert into clinic_people.shift_swaps(id,kind,requester_id,partner_id,day_a,note,status,created_by,partner_by,partner_at) values
    ('${U(601)}','same_day','${PC}','${PA}','2027-02-01','ظرف عائلي','pending_manager','${U(1)}','${U(9)}',now()),
    ('${U(603)}','same_day','${PC}','${PA}','2027-02-03','جدول قديم','pending_manager','${U(1)}','${U(9)}',now()),
    ('${U(604)}','same_day','${PC}','${PA}','2027-02-04','','pending_partner','${U(1)}',null,null);
  insert into clinic_people.shift_swaps(id,kind,requester_id,partner_id,day_a,note,status,created_by) values('${U(602)}','credit_use','${PC}',null,'2027-02-02','يوم بديل','pending_manager','${U(1)}');`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
async function call(db,n,fn,action,payload){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 try{await db.query(`select public.${fn}($1,$2::jsonb)`,[action,JSON.stringify(payload)]);}finally{await db.exec('reset role');}}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id),ids=(v,s)=>by(v,s).map(e=>e.id).sort();
const SRC=['hr_request','hr_mission','hr_attendance','hr_overtime','hr_swap'];
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));
  for(const c of ['00','01','02','03','04','05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  const d10=rows.find(r=>r.chk.startsWith('10 ')).detail;
  assert.match(d10,/hr_request\/training approved/);assert.match(d10,/hr_attendance\/manual approved/);assert.match(d10,/hr_attendance\/import rejected/);assert.match(d10,/decided 6/);
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_hr5a()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,6);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // super admin: everything; owner level → out-of-rule / over-balance leave not blocked, overlap still blocked
 const sa=await as(db,6);
 assert.deepEqual(ids(sa,'hr_request'),[U(101),U(102),U(103),U(104),U(106)],'approved leave hidden');
 const r1=find(sa,U(101));assert.equal(r1.rpc,'hr_command');assert.equal(r1.action,'request_review');assert.equal(r1.amount,null);assert.equal(r1.note_required,true);
 assert.equal(r1.person,'موظف أ');assert.equal(r1.department,'التمريض');assert.equal(r1.leave_type,'annual');assert.equal(+r1.units,2);assert.equal(r1.mine,false);assert.equal(r1.approve_blocked,null);
 assert.equal(find(sa,U(102)).approve_blocked,null,'owner level approves a sick leave without certificate');assert.equal(find(sa,U(103)).approve_blocked,null,'owner level approves over balance');
 assert.match(find(sa,U(106)).approve_blocked,/إجازة متداخلة/);assert.equal(find(sa,U(104)).kind,'training');
 assert.deepEqual(ids(sa,'hr_mission'),[U(111),U(112),U(113)]);
 const m1=find(sa,U(111));assert.equal(m1.kind,'mission');assert.equal(m1.action,'review');assert.equal(m1.rpc,'hr_mission');assert.equal(m1.place,'مستشفى الشيخ زايد');assert.match(m1.from_time,/^09:00/);
 const m2=find(sa,U(112));assert.equal(m2.kind,'travel');assert.equal(m2.action,'travel_review');assert.equal(+m2.travel_minutes,45);assert.equal(m2.reason,'زحمة الطريق');assert.equal(m2.approve_blocked,null);
 assert.match(find(sa,U(113)).approve_blocked,/إجازة معتمدة في الفترة/);
 const at=by(sa,'hr_attendance');assert.equal(at.length,2,'one manual line + one imported file');
 const t1=find(sa,U(201));assert.equal(t1.kind,'manual');assert.equal(t1.rpc,'hr_command');assert.equal(t1.action,'attendance_review');assert.equal(t1.reason,'نسي البصمة');
 const im=find(sa,U(301));assert.equal(im.kind,'import');assert.equal(im.rpc,'hr_payroll_command');assert.equal(im.action,'attendance_import_review');
 assert.equal(+im.rows,2);assert.equal(+im.people,2);assert.equal(+im.absent,1);assert.equal(im.file,'بصمة-ديسمبر.xlsx');assert.equal(im.from,'2027-01-05');
 assert.deepEqual(ids(sa,'hr_overtime'),[U(401),U(402)]);assert.equal(+find(sa,U(401)).minutes,90);assert.equal(find(sa,U(401)).approve_blocked,null);
 assert.equal(find(sa,U(402)).task,'تجهيز حملة');assert.match(find(sa,U(402)).approve_blocked,/مرتبطة بمهمة/);
 assert.deepEqual(ids(sa,'hr_swap'),[U(601),U(602),U(603)],'pending_partner hidden');
 const s1=find(sa,U(601));assert.equal(s1.rpc,'hr_shift_swap_command');assert.equal(s1.action,'approve');assert.equal(s1.partner,'موظف أ');assert.equal(s1.person,'موظف ج');assert.equal(s1.approve_blocked,null);
 assert.match(find(sa,U(602)).approve_blocked,/يوم بديل/);assert.match(find(sa,U(603)).approve_blocked,/جدول الورديات/);
 const hrN=sa.requests.filter(e=>SRC.includes(e.source)).length;assert.equal(hrN,15);
 assert.equal(sa.requests.length-old.requests.length,15);assert.equal(sa.counts.requests,old.counts.requests+15,'super: none mine');assert.equal(sa.counts.total,old.counts.total+15);
 assert.ok(sa.requests.filter(e=>SRC.includes(e.source)).every(e=>e.amount===null&&e.note_required===true&&e.id&&e.rpc&&e.action),'no amount, reason always required');
 // HR access (not owner level): out-of-rule and over-balance leave blocked; his own mission entry is mine
 const hr=await as(db,7);assert.equal(hr.requests.filter(e=>SRC.includes(e.source)).length,15);
 assert.match(find(hr,U(102)).approve_blocked,/خارج القواعد/);assert.match(find(hr,U(103)).approve_blocked,/رصيد الإجازات/);assert.equal(find(hr,U(104)).approve_blocked,null);
 assert.equal(find(hr,U(111)).mine,true,'he recorded it');assert.equal(find(hr,U(112)).mine,false,'travel hours: the employee recorded them');
 assert.equal(hr.counts.requests,old.counts.requests+14);
 // the direct manager (not HR): missions and overtime of his team only
 const mg=await as(db,8);assert.deepEqual(ids(mg,'hr_mission'),[U(111),U(112),U(113)]);assert.deepEqual(ids(mg,'hr_overtime'),[U(401)]);
 assert.equal(by(mg,'hr_request').length+by(mg,'hr_attendance').length+by(mg,'hr_swap').length,0,'manager: no request / attendance / swap');
 // the employee himself: nothing of his own
 const em=await as(db,9);assert.equal(em.requests.filter(e=>SRC.includes(e.source)).length,0);
 const gm=await as(db,2);assert.equal(gm.requests.filter(e=>SRC.includes(e.source)).length,15);
 for(const n of [1,3,4,5]){const v=await as(db,n);assert.equal((v.requests||[]).filter(e=>SRC.includes(e.source)).length,0,ROLES[n]+' sees none');}
 // the buttons' payloads decide through the existing RPCs (HR access)
 await call(db,7,'hr_command','request_review',{id:U(104),decision:'approved',review_note:'مناسبة للقسم'});
 await call(db,7,'hr_mission','travel_review',{id:U(112),decision:'rejected',note:'المسافة قصيرة'});
 await call(db,7,'hr_payroll_command','attendance_import_review',{id:U(301),decision:'approved',review_note:'مطابق للبصمة'});
 await call(db,7,'hr_overtime','review',{id:U(401),approve:false,note:'مش مطلوبة'});
 await call(db,7,'hr_shift_swap_command','reject',{id:U(601),note:'نقص في الوردية'});
 await assert.rejects(()=>call(db,7,'hr_mission','review',{id:U(111),decision:'approved',note:'تمام كده'}),/المراجعة للموارد البشرية/,'maker cannot decide');
 const af=await as(db,7);for(const id of [U(104),U(112),U(301),U(401),U(601)])assert.equal(find(af,id),undefined,'decided row leaves the list');
 assert.equal(af.counts.requests,hr.counts.requests-5);
 // a swap that now conflicts with an approved one → blocked
 await db.exec(`update clinic_people.shift_swaps set status='approved' where id='${U(601)}';insert into clinic_people.shift_swaps(id,kind,requester_id,partner_id,day_a,note,status,created_by,partner_by) values('${U(605)}','same_day','${PC}','${PA}','2027-02-01','','pending_manager','${U(1)}','${U(9)}')`);
 assert.match(find(await as(db,6),U(605)).approve_blocked,/تبديل آخر/);
 // a broken part drops itself only
 await db.exec('drop table clinic_people.shift_swaps cascade');const br=await as(db,6);assert.equal(by(br,'hr_swap').length,0);assert.equal(by(br,'hr_overtime').length,1,'others stay');
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a")).rows[0].a,true);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.inbox5a_block(text,uuid)') x")).rows[0].x,null);
 await db.close();
 console.log('PASS inbox HR 5a SQL: live file all true on stand-ins, five HR sources per RPC gate (super / GM / HR access / direct manager / employee / FM / accountant / page / supervisor), mission vs travel, manual vs imported attendance, mine, blocks (overlap, out of rule, balance, task, swap conflict / credit / schedule), decide payloads, re-run refused, broken part isolated, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
