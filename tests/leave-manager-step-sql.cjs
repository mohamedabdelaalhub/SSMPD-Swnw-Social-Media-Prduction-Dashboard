// ci:fast
// 20261220080000 — leave: the direct manager first, then HR (owner 2026-12-20 «الاتنين»). PGlite over stand-ins shaped like the live
// clinic_people tables, hr_command ('request' / 'request_review') and a base orange-button inbox that lists HR rows (as batch 5a does):
// the live dry-run file runs here as written (every check true); routing (manager / none / manager is the requester / inactive manager
// account / existing pending rows untouched); HR waits for the manager; the manager cannot give the final approval; manager rejection ends
// the request; a manager change or the owner level unblocks; orange-button rows, holds and counts; cancel still allowed; re-run refused;
// exact rollback (inbox byte for byte, columns gone).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220080000_leave_manager_step.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220080000_leave_manager_step.rollback.sql','utf8');
const L=fs.readFileSync('tests/leave-manager-step-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/\nrollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
// 1 super · 2 HR officer · 3 HR officer 2 · 4 manager M · 5 employee E (under M) · 6 employee F (no manager) · 7 page manager · 8 manager N (inactive account)
const ACT={1:['super_admin',false,true],2:['page_manager',true,true],3:['page_manager',true,true],4:['page_manager',false,true],5:['page_manager',false,true],6:['page_manager',false,true],7:['page_manager',false,true],8:['page_manager',false,false]};
const STANDINS=`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_people;create schema auth;
create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid unique,email text,name text,role text,active boolean default true,has_hr_access boolean default false);
create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb)->>'sub'),'')::uuid$$;
create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
create function public.is_super() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
create function public.guard_hr() returns trigger language plpgsql security definer as $$begin
  if not public.is_super() then if tg_op='INSERT' then if new.has_hr_access then raise exception 'الصلاحيات للسوبر أدمن';end if;
  elsif new.has_hr_access is distinct from old.has_hr_access then raise exception 'الصلاحيات للسوبر أدمن';end if;end if;return new;end$$;
create trigger guard_hr before insert or update on public.admins for each row execute function public.guard_hr();
create function clinic_people.manage() returns boolean language sql stable security definer as $$
  select exists(select 1 from public.admins where id=public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager')))$$;
create function clinic_people.is_owner_level() returns boolean language sql stable security definer as $$select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager'))$$;
create sequence clinic_people.person_code;
create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null default 'EMP-'||lpad(nextval('clinic_people.person_code')::text,6,'0'),admin_id uuid unique references public.admins(id),
  full_name text not null,kind text default 'employee',department text default '',status text not null default 'active',manager_id uuid references clinic_people.people(id),created_by uuid not null);
create function clinic_people.visible(p uuid) returns boolean language sql stable security definer as $$select public.my_admin_id() is not null and exists(select 1 from clinic_people.people where id=p and (clinic_people.manage() or admin_id=public.my_admin_id()))$$;
create table clinic_people.requests(id uuid primary key default gen_random_uuid(),person_id uuid not null references clinic_people.people(id),kind text not null,from_date date not null,to_date date not null,units numeric not null,
  note text not null,status text not null default 'pending' check(status in ('pending','approved','rejected','cancelled')),created_by uuid not null references public.admins(id),reviewed_by uuid references public.admins(id),review_note text,
  created_at timestamptz not null default now(),leave_type text,rule_breaks text[] not null default '{}',notice_reason text,exception_by uuid);
create table clinic_people.audit(id bigint generated always as identity primary key,actor_id uuid not null,action text not null,record_id uuid not null,before_data jsonb,after_data jsonb,created_at timestamptz default now());
create function public.hr_command(p_action text,p_payload jsonb) returns uuid language plpgsql security definer as $$
declare me uuid:=public.my_admin_id();m boolean:=clinic_people.manage();pid uuid:=nullif(p_payload->>'person_id','')::uuid;v uuid;r clinic_people.requests;begin
 if me is null then raise exception 'سجل الدخول';end if;
 if p_action='request' then
  if not clinic_people.visible(pid) then raise exception 'ملف الموظف غير متاح';end if;
  insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,created_by,leave_type) values(pid,p_payload->>'kind',(p_payload->>'from_date')::date,(p_payload->>'to_date')::date,(p_payload->>'units')::numeric,p_payload->>'note',me,
   case when p_payload->>'kind'='leave' then coalesce(nullif(p_payload->>'leave_type',''),'annual') end) returning id into v;
 elsif p_action='request_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.status<>'pending' or r.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الطلب يحتاج مراجعًا آخر وسبب القرار';end if;
  update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=r.id returning id into v;
 else raise exception 'إجراء غير متاح';end if;
 insert into clinic_people.audit(actor_id,action,record_id) values(me,p_action,v);return v;end$$;
create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$
declare me uuid:=public.my_admin_id();hr boolean:=clinic_people.manage();vis boolean;x jsonb:='[]';n int;begin
 vis:=hr or public.is_super() or exists(select 1 from clinic_people.people p join clinic_people.people m on m.id=p.manager_id where m.admin_id=me and p.status<>'ended');
 if not vis then return jsonb_build_object('visible',false);end if;
 if hr then select coalesce(jsonb_agg(jsonb_build_object('source','hr_request','kind',q.kind,'id',q.id,'mine',q.created_by=me or p.admin_id is not distinct from me,'rpc','hr_command','action','request_review') order by q.created_at),'[]')
   into x from clinic_people.requests q join clinic_people.people p on p.id=q.person_id where q.status='pending' and q.kind<>'mission';end if;
 select count(*) into n from jsonb_array_elements(x) e where not (e->>'mine')::boolean;
 return jsonb_build_object('visible',true,'requests',x,'shifts','[]'::jsonb,'counts',jsonb_build_object('requests',n,'total',n));end$$;
grant execute on function public.hr_command(text,jsonb),public.clinic_review_inbox() to authenticated;
revoke all on schema clinic_people from public,authenticated;revoke all on schema clinic_finance from public,authenticated;`;
const SEED=`set request.jwt.claim.sub='${U(901)}';
${Object.entries(ACT).map(([n,[r,h,a]])=>`insert into auth.users(id) values('${U(900+ +n)}');insert into public.admins(id,user_id,name,role,has_hr_access,active) values('${U(n)}','${U(900+ +n)}','${r}${n}','${r}',${h},${a});`).join('')}
reset request.jwt.claim.sub;
insert into clinic_people.people(id,admin_id,full_name,created_by) values('${U(40)}','${U(4)}','مدير م','${U(1)}'),('${U(48)}','${U(8)}','مدير ن','${U(1)}');
insert into clinic_people.people(id,admin_id,full_name,manager_id,created_by) values('${U(50)}','${U(5)}','موظف ه','${U(40)}','${U(1)}'),('${U(51)}',null,'موظف بلا حساب','${U(48)}','${U(1)}');
insert into clinic_people.people(id,admin_id,full_name,created_by) values('${U(60)}','${U(6)}','موظف ف','${U(1)}');`;
async function fresh(){const db=new PGlite();await db.exec(STANDINS);await db.exec(SEED);return db;}
async function as(db,n,sql,args){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);try{return (await db.query(sql,args||[])).rows[0];}finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
const leave=async(db,n,person,day)=>(await as(db,n,`select public.hr_command('request',jsonb_build_object('person_id',$1::text,'kind','leave','leave_type','annual','from_date',$2::text,'to_date',$2::text,'units',1,'note','إجازة سنوية')) v`,[person,day])).v;
const review=(db,n,id,dec)=>as(db,n,`select public.hr_command('request_review',jsonb_build_object('id',$1::text,'decision',$2::text,'review_note','قرار مراجعة')) v`,[id,dec]);
const mgr=(db,n,id,act,note)=>as(db,n,`select public.hr_leave_manager($1::text,jsonb_build_object('id',$2::text,'note',$3::text)) v`,[act,id,note]).then(r=>r.v);
const inbox=async(db,n)=>(await as(db,n,`select public.clinic_review_inbox() v`)).v;
const row=(ib,src,id)=>(ib.requests||[]).find(e=>e.source===src&&e.id===id)||null;
const req=async(db,id)=>(await db.query(`select * from clinic_people.requests where id=$1`,[id])).rows[0];
(async()=>{
  // the live file, as written
  {const d=await fresh();const res=await d.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
   for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' — '+r.detail);assert.equal(rows.length,13);console.log('live file in PGlite: '+rows.length+' checks ok');}
  const db=await fresh();
  const old=await leave(db,5,U(50),'2099-01-05');   // pending before the migration: untouched
  const ib0=(await db.query(`select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m`)).rows[0].m;
  await db.exec(M);
  assert.equal((await req(db,old)).manager_status,null,'existing pending rows untouched');
  // routing
  const a=await leave(db,5,U(50),'2099-02-01');let r=await req(db,a);assert.equal(r.manager_status,'waiting');assert.equal(r.manager_admin_id,U(4));
  const f=await leave(db,6,U(60),'2099-02-02');assert.equal((await req(db,f)).manager_status,null,'no manager → straight to HR');
  const byHr=await leave(db,2,U(50),'2099-02-03');assert.equal((await req(db,byHr)).manager_status,'waiting','HR filing for E still goes to M first');
  await db.query(`insert into clinic_people.requests(person_id,kind,leave_type,from_date,to_date,units,note,created_by) values($1,'leave','annual','2099-02-04','2099-02-04',1,'من المدير',$2)`,[U(50),U(4)]);
  assert.equal((await db.query(`select manager_status from clinic_people.requests where from_date='2099-02-04'`)).rows[0].manager_status,null,'manager is the requester → HR');
  const noAcct=await leave(db,2,U(51),'2099-02-05');assert.equal((await req(db,noAcct)).manager_status,null,'inactive manager account → HR');
  const perm=await as(db,5,`select public.hr_command('request',jsonb_build_object('person_id',$1::text,'kind','permission','from_date','2099-02-06','to_date','2099-02-06','units',1,'note','إذن ساعة')) v`,[U(50)]);
  assert.equal((await req(db,perm.v)).manager_status,null,'only leave gets the manager step');
  // orange button
  let h=await inbox(db,2);assert.equal(row(h,'hr_request',a),null,'HR: held back');assert.ok(row(h,'hr_request',f),'HR: F shown');
  assert.equal(h.counts.total,h.requests.filter(e=>!e.mine).length,'HR count = shown rows');
  let m=await inbox(db,4);const mr=row(m,'hr_leave_manager',a);assert.ok(mr,'manager row');assert.equal(mr.person,'موظف ه');assert.equal(mr.rpc,'hr_leave_manager');
  assert.ok(row(m,'hr_leave_manager',byHr));assert.equal(m.counts.total,2,'manager count');
  let s=await inbox(db,1);assert.equal(row(s,'hr_request',a).manager_waiting,true,'owner level: flagged');
  assert.equal((await inbox(db,7)).visible,false);
  // HR waits; refusals
  await assert.rejects(review(db,2,a,'approved'),/المدير المباشر الأول/);await assert.rejects(review(db,2,a,'rejected'),/المدير المباشر الأول/);
  await assert.rejects(mgr(db,7,a,'approve','موافق'),/للمدير المباشر/);await assert.rejects(mgr(db,5,a,'approve','موافق'),/للمدير المباشر/);
  await assert.rejects(mgr(db,4,a,'approve',''),/سبب/);await assert.rejects(mgr(db,4,f,'approve','موافق'),/مش مستني/);await assert.rejects(mgr(db,4,a,'hold','x'),/غير معروف/);
  // manager approves → HR
  const ok=await mgr(db,4,a,'approve','الوردية متغطية');assert.equal(ok.manager_status,'approved');assert.equal(ok.status,'pending');
  assert.ok(row(await inbox(db,2),'hr_request',a),'HR sees it now');assert.equal(row(await inbox(db,4),'hr_leave_manager',a),null);
  assert.equal(Number((await db.query(`select count(*) n from clinic_people.audit where action='leave_manager_approve'`)).rows[0].n),1);
  await db.exec(`set request.jwt.claim.sub='${U(901)}';update public.admins set has_hr_access=true where id='${U(4)}';reset request.jwt.claim.sub`);
  await assert.rejects(review(db,4,a,'approved'),/غير المدير المباشر/,'the manager cannot also approve as HR');
  await review(db,2,a,'approved');assert.equal((await req(db,a)).status,'approved');
  await db.exec(`set request.jwt.claim.sub='${U(901)}';update public.admins set has_hr_access=false where id='${U(4)}';reset request.jwt.claim.sub`);
  // manager rejects → ended
  await mgr(db,4,byHr,'reject','مفيش تغطية');r=await req(db,byHr);assert.equal(r.status,'rejected');assert.equal(r.reviewed_by,U(4));assert.match(r.review_note,/^رفض المدير المباشر: مفيش تغطية/);
  assert.equal(row(await inbox(db,2),'hr_request',byHr),null);
  // manager changed → no longer blocks; owner level decides directly; cancel allowed
  const c=await leave(db,5,U(50),'2099-03-01');await db.exec(`update clinic_people.people set manager_id=null where id='${U(50)}'`);
  assert.ok(row(await inbox(db,2),'hr_request',c),'manager removed → HR sees it');await review(db,3,c,'rejected');
  await db.exec(`update clinic_people.people set manager_id='${U(40)}' where id='${U(50)}'`);
  const d=await leave(db,5,U(50),'2099-03-02');await review(db,1,d,'approved');assert.equal((await req(db,d)).status,'approved','owner level without waiting');
  const e=await leave(db,5,U(50),'2099-03-03');await db.query(`update clinic_people.requests set status='cancelled' where id=$1`,[e]);
  // re-run refused, exact rollback
  await assert.rejects(db.exec(M),/تم تطبيق/);await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m`)).rows[0].m,ib0,'inbox restored');
  assert.equal(Number((await db.query(`select count(*) n from information_schema.columns where table_schema='clinic_people' and table_name='requests' and column_name like 'manager%'`)).rows[0].n),0);
  await review(db,2,old,'approved');assert.equal((await req(db,old)).status,'approved','HR flow as before after rollback');
  console.log('leave-manager-step-sql: PASS');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
