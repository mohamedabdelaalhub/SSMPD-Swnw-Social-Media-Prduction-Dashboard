// ci:fast
// «✦ مساعد الاستقبال» — a refund that already left (owner 2026-12-08, mig 20261208120000, PR C). PGlite, reception bridge boot, the real
// 20261207700000 + 20261208100000 + 20261208110000 first; public.clinic_reception_refund_settlement is a stand-in with the SAME 'file'
// checks / messages as 20261207850000 (that file needs the whole accounts stack; the live dry-run uses the real one).
//   «سجّل» = nothing filed (tried + rolled back, same messages); «ابعت للاعتماد» = the screen's 'file' AS THE MEMBER with the action id as
//   its token (a double click files once), awaiting the financial manager; only the asker confirms; one pending per case; expiry / drop
//   change nothing; can.refund follows the screen's own gate ('options'); earlier kinds intact; audit; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIGS=['supabase/migrations/20261207700000_reception_assistant_pending.sql','supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','supabase/migrations/20261208110000_assistant_report_void.sql'];
const MIG='supabase/migrations/20261208120000_assistant_refund.sql',RB='supabase/rollbacks/20261208120000_assistant_refund.rollback.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec('reset role');await db.exec('alter table admins add column if not exists user_id uuid;update admins set user_id=id');
 await db.exec(`create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(),recipient_admin_id uuid not null,kind text not null constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')),title text,body text,link jsonb,created_at timestamptz default now(),read_at timestamptz);
   create table if not exists public.admin_extra_roles(admin_id uuid,role text);
   create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,reported_by uuid,status text default 'open',history jsonb,created_at timestamptz default now());
   create function public.clinic_finance_corrections(p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language sql as $f$ select '{}'::jsonb $f$;`);
 for(const f of MIGS)await db.exec(fs.readFileSync(f,'utf8'));
 // stand-in of the screen (20261207850000 'file' / 'options': the same checks, in the same order, same messages)
 await db.exec(`create table clinic_reception.refund_standin(id uuid primary key default gen_random_uuid(),workspace_id uuid,token uuid,invoice_id uuid,amount numeric,payload jsonb,created_by uuid,status text default 'pending',unique(workspace_id,created_by,token));
  create function public.clinic_reception_refund_settlement(p_workspace uuid,p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
  declare me uuid:=public.my_admin_id(); p jsonb:=coalesce(p_payload,'{}'); s clinic_reception.refund_standin%rowtype; i clinic_reception.invoices%rowtype; v_amt numeric; v_at timestamptz;
  begin
   if me is null then raise exception 'سجل الدخول'; end if;
   perform clinic_reception.access(p_workspace,'book');
   if p_action='options' then return jsonb_build_object('staff','[]'::jsonb,'shifts','[]'::jsonb); end if;
   if p_action<>'file' then raise exception 'stand-in: file / options only'; end if;
   if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
   select * into s from clinic_reception.refund_standin x where x.workspace_id=p_workspace and x.created_by=me and x.token=p_token;
   if found then return jsonb_build_object('id',s.id,'status',s.status); end if;
   v_amt:=nullif(p->>'amount','')::numeric; v_at:=nullif(p->>'paid_at','')::timestamptz;
   if v_amt is null or v_amt<=0 or v_amt<>round(v_amt,2) then raise exception 'اكتب المبلغ اللي رجع'; end if;
   if v_at is null or v_at>now()+interval '5 minutes' then raise exception 'اكتب امتى اتدفع (التاريخ والساعة) — مش في المستقبل'; end if;
   if nullif(p->>'paid_by','') is null or not exists(select 1 from public.admins a where a.id=(p->>'paid_by')::uuid) then raise exception 'اختار مين اللي دفع'; end if;
   if coalesce(p->>'channel','') not in ('shift','instapay','bank','pocket') then raise exception 'اختار اتدفع منين'; end if;
   if coalesce(p->>'reason_kind','') not in ('service','price','wait','other') then raise exception 'اختار سبب الاسترداد'; end if;
   if length(btrim(coalesce(p->>'reason','')))<5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
   if coalesce(p->>'fee_policy','') not in ('center','doctor') then raise exception 'اختار الأتعاب على مين'; end if;
   select * into i from clinic_reception.invoices where id=nullif(p->>'invoice_id','')::uuid and workspace_id=p_workspace and kind='service';
   if not found then raise exception 'اختار الحالة (فاتورة خدمة اتنفذت)'; end if;
   if exists(select 1 from clinic_reception.refund_standin x where x.invoice_id=i.id and x.status='pending') then raise exception 'فيه طلب على نفس الحالة مستني المراجعة'; end if;
   if p->>'channel'='shift' then raise exception 'الدرج ده اتقفل — الوردية المقفولة ما بتتعدلش. اختار «من جيب» الموظف أو اتكلم مع الحسابات'; end if;
   if p->>'channel' in ('instapay','bank') and length(coalesce(p->>'reference',''))<2 then raise exception 'اكتب رقم العملية / التحويل'; end if;
   if v_amt>i.amount then raise exception 'المبلغ أكبر من اللي ينفع يرجع على الحالة دي (% ج)',i.amount; end if;
   insert into clinic_reception.refund_standin(workspace_id,token,invoice_id,amount,payload,created_by) values(p_workspace,p_token,i.id,v_amt,p,me) returning * into s;
   return jsonb_build_object('id',s.id,'status',s.status);
  end $f$; grant execute on function public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid) to authenticated;`);
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 await as(1);const w=await call('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Date.now()+86400000));
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),asst=(a,p)=>call('clinic_reception_assistant',[w,a,p]);
 const owner=async(q,v)=>{await db.exec('reset role');return (await db.query(q,v)).rows;};
 let s=await call('clinic_reception_snapshot',[w,day,day]);const pat=s.patients[0].id,pro=s.providers[0].id,svc=s.services[0];
 await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']});await cmd('member',{admin_id:id(2),capabilities:['view','book','execute','review']});
 await cmd('member',{admin_id:id(3),capabilities:['view']});
 const ag=(await cmd('agreement',{provider_id:pro,service_code:svc.code,rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-RF'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+8*3600e3).toISOString()});
 const nowSlot=k=>new Date(Math.ceil(Date.now()/900e3)*900e3+k*1800e3).toISOString();
 await as(4);
 const b1=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc.id,starts_at:nowSlot(0),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
 const v1=(await cmd('arrive',{id:b1})).id;
 const o1=(await owner('select id from clinic_reception.orders where visit_id=$1',[v1]))[0].id;await as(4);await cmd('execute',{id:o1});
 const inv=(await owner("select id,amount from clinic_reception.invoices where visit_id=$1 and kind='service'",[v1]))[0];assert(inv,'a service invoice');
 const paidAt=new Date(Date.now()-600e3).toISOString();
 const base={invoice_id:inv.id,amount:String(Math.min(50,Number(inv.amount))),paid_at:paidAt,channel:'pocket',reason_kind:'service',reason:'شكوى من الخدمة — تجربة',fee_policy:'center'};
 await as(4);
 // can
 const can=await asst('can',{});assert.equal(can.refund,true);
 await as(3);assert.equal((await asst('can',{})).refund,false,'view only → the screen refuses → no refund');await as(4);
 // «سجّل»: same messages, nothing filed
 await assert.rejects(()=>asst('hold_refund',{...base,reason:'زعل'}),/اكتب السبب/);
 await assert.rejects(()=>asst('hold_refund',{...base,fee_policy:null}),/الأتعاب على مين/);
 await assert.rejects(()=>asst('hold_refund',{...base,channel:'instapay'}),/رقم العملية/);
 await assert.rejects(()=>asst('hold_refund',{...base,channel:'shift'}),/الوردية المقفولة ما بتتعدلش/);
 await assert.rejects(()=>asst('hold_refund',{...base,paid_at:new Date(Date.now()+3600e3).toISOString()}),/مش في المستقبل/);
 await assert.rejects(()=>asst('hold_refund',{...base,amount:String(Number(inv.amount)+1)}),/المبلغ أكبر/);
 await assert.rejects(()=>asst('hold_refund',{...base,invoice_id:'00000000-0000-4000-8000-000000000009'}),/اختار الحالة/);
 const h1=await asst('hold_refund',base);assert.deepEqual([h1.kind,h1.state,h1.invoice_id],['refund','pending',inv.id]);
 let A=(await owner('select payload from clinic_reception.assistant_actions where id=$1',[h1.id]))[0].payload;assert.equal(A.paid_by,id(4),'payer defaults to the member');
 assert.equal((await owner('select count(*)::int n from clinic_reception.refund_standin'))[0].n,0,'«سجّل» files nothing');
 await assert.rejects(()=>asst('hold_refund',base),/مستني تأكيد/,'one pending per case');
 // only the asker confirms
 await as(2);await assert.rejects(()=>asst('confirm',{id:h1.id}),/للي طلب العملية بس/);
 await as(4);const c1=await asst('confirm',{id:h1.id});assert.deepEqual([c1.state,c1.awaiting_approval],['confirmed',true]);
 let R=await owner('select token,created_by,status,amount from clinic_reception.refund_standin');
 assert.deepEqual(R.map(r=>[r.token,r.created_by,r.status,Number(r.amount)]),[[h1.id,id(4),'pending',Number(base.amount)]],'filed as the member, token = the action id, waiting for approval');
 assert.equal((await asst('confirm',{id:h1.id})).state,'confirmed','a second click does nothing');
 assert.equal((await owner('select count(*)::int n from clinic_reception.refund_standin'))[0].n,1);
 // a pending screen request on the case → refused at «سجّل»
 await assert.rejects(()=>asst('hold_refund',{...base,channel:'instapay',reference:'IP-1'}),/مستني المراجعة/);
 // drop / expiry change nothing
 await owner("update clinic_reception.refund_standin set status='approved'");await as(4);
 const h2=await asst('hold_refund',{...base,channel:'instapay',reference:'IP-77'});assert.equal((await asst('cancel',{id:h2.id})).state,'cancelled');
 const h3=await asst('hold_refund',{...base,channel:'instapay',reference:'IP-78'});await owner(`update clinic_reception.assistant_actions set expires_at=now()-interval '1 second' where id=$1`,[h3.id]);
 await as(4);assert.equal((await asst('confirm',{id:h3.id})).state,'expired');assert.equal((await owner('select count(*)::int n from clinic_reception.refund_standin'))[0].n,1);
 // earlier kinds still answer
 const hr=await asst('hold_report',{appointment_id:b1,kind:'price',description:'الخصم ناقص — تجربة'});assert.equal(hr.kind,'report');await asst('cancel',{id:hr.id});
 // audit
 const au=await owner(`select count(*)::int n from clinic_reception.audit where action in ('assistant_hold','assistant_confirm') and detail->>'kind'='refund'`);assert.equal(au[0].n,4);
 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 await as(4);await assert.rejects(()=>asst('hold_refund',base),/إجراء غير معروف/);
 assert.equal((await asst('hold_report',{appointment_id:b1,kind:'source',description:'المصدر غلط — تجربة'})).kind,'report','PR B intact after the rollback');
 console.log('PASS assistant refund (mig 20261208120000): can = the screen gate, «سجّل» files nothing (same messages: reason, fee on whom, number, closed drawer, future, over the amount), payer = the member, one pending per case, «ابعت للاعتماد» = the screen\'s file as the member with the action id as token (double click once), awaiting approval, expiry / drop nothing, earlier kinds intact, audit, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
