// ci:fast
// 20261214130000 «اعتماد التشغيل» (item 3, non-money part; owner defaults relayed by main chat 2026-12-14). PGlite with stubs of the
// reception request / finance pieces + the real migration:
//  * no ops approver in the workspace → a «الزيارة اتسجلت غلط» request is NOT held (nothing blocks before the right is given);
//  * super admin grants the right (GM too; a reception member cannot); then «الزيارة اتسجلت غلط» (service_void + visit_void) and
//    «تعديل الزيارة» (visit_edit) start ops_status pending, a normal service_void / refund do not;
//  * the finance review refuses while ops is pending; the ops approver cannot decide his own request; reject closes it with the note;
//    approve lets finance decide, but never the same person who approved it as ops;
//  * the finance inbox keeps every request and tags the ops-pending one; exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261214130000_ops_approval_step.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214130000_ops_approval_step.rollback.sql','utf8');
{const L=fs.readFileSync('tests/ops-approval-step-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={rec:'00000000-0000-0000-0000-0000000000a1',sh:'00000000-0000-0000-0000-0000000000b1',di:'00000000-0000-0000-0000-0000000000b2',fin:'00000000-0000-0000-0000-0000000000f1',su:'00000000-0000-0000-0000-0000000000e1',gm:'00000000-0000-0000-0000-0000000000e2'};
 const WS='11111111-1111-1111-1111-111111111111';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  insert into public.admins values('${A.rec}','منى','reception',true),('${A.sh}','شروق','reception',true),('${A.di}','دينا','reception',true),('${A.fin}','المدير المالي','financial_manager',true),('${A.su}','سوبر','super_admin',true),('${A.gm}','مدير عام','general_manager',true);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select public.has_role('financial_manager')$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${WS}','live');
  create table clinic_reception.members(workspace_id uuid,admin_id uuid,capabilities text[]);
  insert into clinic_reception.members select '${WS}',id,array['view'] from public.admins;
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),snapshot jsonb);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),order_id uuid,patient_id uuid);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,payload jsonb,reason text,
    status text default 'pending',created_by uuid,created_at timestamptz default now(),reviewed_by uuid,review_note text);
  create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create function clinic_reception.admin_name(a uuid) returns text language sql stable as $$select name from public.admins where id=a$$;
  create function clinic_reception.review_operation(p_workspace uuid,p_payload jsonb,p_me uuid) returns jsonb language plpgsql as $f$begin
    update clinic_reception.requests set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end,reviewed_by=p_me where id=(p_payload->>'id')::uuid;return jsonb_build_object('base',true);end$f$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select jsonb_build_object('visible',true,'requests',coalesce((select jsonb_agg(jsonb_build_object('source','rx_request','id',id) order by created_at) from clinic_reception.requests where status='pending'),'[]'::jsonb),'counts',jsonb_build_object('total',1))$$;`);
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const pt=(await one("insert into clinic_reception.patients(name) values('مريض تجربة') returning id")).id,od=(await one(`insert into clinic_reception.orders(snapshot) values('{"name":"أشعة"}') returning id`)).id;
 const inv=(await one('insert into clinic_reception.invoices(order_id,patient_id) values($1,$2) returning id',[od,pt])).id;
 const file=async(kind,payload)=>(await one(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,created_by) values($1,$2,$3,100,$4::jsonb,'غلط في التسجيل',$5) returning id`,[WS,kind,inv,JSON.stringify(payload),A.rec])).id;
 const st=async id=>await one('select status,ops_status,ops_by,review_note from clinic_reception.requests where id=$1',[id]);
 const ops=(a,p)=>one('select public.clinic_reception_ops_approval($1,$2,$3::jsonb) r',[WS,a,JSON.stringify(p||{})]).then(x=>x.r);
 const review=(id,approve)=>one('select clinic_reception.review_operation($1,$2::jsonb,public.my_admin_id()) r',[WS,JSON.stringify({id,approve,note:'تمام'})]).then(x=>x.r);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // no approver yet → nothing held
 let r0=await file('service_void',{visit_void:true});assert.equal((await st(r0)).ops_status,null,'no ops approver in the workspace → not held');
 // grant: super admin / GM only
 await as(A.rec);await assert.rejects(()=>ops('grant',{admin_id:A.sh}),/السوبر أدمن أو المدير العام/);
 await as(A.su);await ops('grant',{admin_id:A.sh});await as(A.gm);await ops('grant',{admin_id:A.di});
 assert.equal((await ops('approvers')).filter(x=>x.ops).length,2);
 // which requests are held
 const v1=await file('service_void',{visit_void:true}),e1=await file('visit_edit',{changes:[]}),s1=await file('service_void',{}),f1=await file('refund',{});
 assert.equal((await st(v1)).ops_status,'pending','cancel after arrival held');assert.equal((await st(e1)).ops_status,'pending','visit edit held');
 assert.equal((await st(s1)).ops_status,null,'a normal service void is not');assert.equal((await st(f1)).ops_status,null,'a refund is not');
 // the inbox keeps them all and tags the held ones
 await as(A.fin);const ib=(await one('select public.clinic_review_inbox() r')).r.requests;
 assert.equal(ib.length,5,'nothing hidden');assert.equal(ib.filter(x=>x.ops_pending).map(x=>x.id).sort().join(),[v1,e1].sort().join());
 // finance waits
 await assert.rejects(()=>review(v1,true),/مستني «اعتماد التشغيل»/);
 // queue: approvers only
 await as(A.rec);await assert.rejects(()=>ops('queue'),/اعتماد التشغيل/);
 await as(A.sh);const Q=await ops('queue');assert.deepEqual(Q.map(x=>x.id).sort(),[v1,e1].sort());assert.equal(Q.find(x=>x.id===v1).visit_void,true);assert.equal(Q[0].patient,'مريض تجربة');
 await assert.rejects(()=>ops('decide',{id:v1,approve:true,note:''}),/اكتب سبب/);
 // reject closes
 await ops('decide',{id:e1,approve:false,note:'الدكتور صح'});let s=await st(e1);assert.equal(s.status,'rejected');assert.equal(s.ops_status,'rejected');assert.match(s.review_note,/رفض التشغيل: الدكتور صح/);
 // approve → finance decides, but not the same person
 await ops('decide',{id:v1,approve:true,note:'الزيارة فعلاً غلط'});s=await st(v1);assert.equal(s.status,'pending');assert.equal(s.ops_status,'approved');assert.equal(s.ops_by,A.sh);
 await assert.rejects(()=>review(v1,true),/المراجعة المالية لحد تاني/,'ops approver cannot also be the finance reviewer');
 await as(A.fin);assert.equal((await review(v1,true)).base,true);assert.equal((await st(v1)).status,'approved');
 // own request
 const own=(await one(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,created_by) values($1,'visit_edit',$2,0,'{}','x',$3) returning id`,[WS,inv,A.di])).id;
 await as(A.di);await assert.rejects(()=>ops('decide',{id:own,approve:true,note:'تمام'}),/إنت اللي قدّمته/);
 // revoke
 await as(A.su);await ops('revoke',{admin_id:A.di});assert.equal((await ops('approvers')).filter(x=>x.ops).length,1);
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action in ('ops_approved','ops_rejected')")).n,2);
 // exact rollback
 await db.exec(RB);assert.equal((await one("select to_regprocedure('public.clinic_reception_ops_approval(uuid,text,jsonb)') r")).r,null);
 assert.equal((await one("select count(*)::int n from information_schema.columns where table_schema='clinic_reception' and table_name='requests' and column_name like 'ops_%'")).n,0);
 assert.equal((await one("select to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') r")).r!==null,true);
 await as(A.fin);const nr=await file('visit_edit',{});assert.equal((await review(nr,true)).base,true,'finance review back to the previous body');
 assert.equal((await one('select public.clinic_review_inbox() r')).r.visible,true,'inbox back');
 console.log('PASS «اعتماد التشغيل»: no approver → nothing held; super admin / GM grant + revoke; «الزيارة اتسجلت غلط» + «تعديل الزيارة» held, other requests not; inbox keeps all + tags; finance waits, ops ≠ finance, own request refused, reject closes with the note; exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
