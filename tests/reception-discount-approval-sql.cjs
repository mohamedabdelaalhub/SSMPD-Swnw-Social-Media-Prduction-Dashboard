// ci:fast
// 20261228140000 — reception discount of 31–50 % asked from the booking, one approval (owner 2026-12-29). PGlite: the real booking commands, the real discount
// chain (family / staff / Vezeeta / offers), the real exceptional discount + waivers, decision notices, inbox part and direct-manager function.
//  A) ≤ 30 % as before; 31–50 % → the booking is saved with no discount + ONE pending request; > 50 %, a short reason, a payer, an offer, a second discount refused;
//  B) who decides: the asker's direct manager (HR), GM, FM, super admin — never the asker, never another employee, first decision counts, reject needs a reason;
//  C) arrival: approved → on the line (net, execution, doctor's fee exactly like today's exceptional discount); pending → full price until approved; rejected → full price;
//  D) booking cancelled / another service / a payer closes the request with a reason; a new version of the same service keeps it; withdraw;
//  E) the inbox row (prices before / after, booking or visit) for each approver, the asker's notice, the collect review; F) refused rerun, exact rollback, live file.
// Invented people and figures only.
const fs=require('fs'),assert=require('node:assert/strict'),{randomUUID}=require('crypto'),boot=require('./helpers/reception.cjs'),{prereq}=require('./helpers/discount-approval-db.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261228140000_reception_discount_approval.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261228140000_reception_discount_approval.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/reception-discount-approval-live-rollback.sql','utf8');
const part=(s,k)=>s.split('-- >>> '+k+' >>>\n')[1].split('-- <<< '+k+' <<<')[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'),'live dry-run body == migration body');assert.equal(part(LIVE,'rollback'),part(RB,'rollback'),'live rollback == rollback file');assert.match(LIVE.trim(),/rollback;$/);
const BOOT=['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere','booking_payer_kind'];
(async()=>{const {db,as,rpc,id}=await boot(BOOT);
try{
 await db.exec('reset role');await db.exec("alter table admins add column if not exists name text");
 await db.query("insert into admins(id,role,name) values($1,'reception','المدير المباشر'),($2,'financial_manager','المدير المالي'),($3,'general_manager','المدير العام'),($4,'reception','زميل')",[4,5,6,7].map(id));
 await db.exec("update admins set name='موظف الاستقبال' where role='reception' and name is null;update admins set name='سوبر أدمن' where role='super_admin'");
 await as(1);const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t}),LR=(a,p)=>rpc('clinic_reception_line_relief',{p_workspace:w,p_action:a,p_payload:p||{},p_token:randomUUID()});
 const q=async(s,v)=>{await db.exec('reset role');return (await db.query(s,v)).rows;};
 await as(1);const snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today}),pro=snap.providers[0],dept=pro.department;
 for(const n of [3,4,7])await cmd('member',{admin_id:id(n),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 const svc=async(code,price)=>(await cmd('service',{code,name:'خدمة '+code,department:dept,price,minutes:5,bom:[]})).id;
 const K=await svc('KSHF',1000),S=await svc('SESS',800),LAB=await svc('LABX',300),OFF=await svc('OFFR',600);
 const ag=(await cmd('agreement',{provider_id:pro.id,service_code:'KSHF',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2040-01-01',reference:'AG'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 const tm=new Date(Date.now()+86400e3).toISOString().slice(0,10);await cmd('availability',{provider_id:pro.id,starts_at:today+'T00:00:00Z',ends_at:today+'T21:55:00Z'});
 await prereq(db,{LAB,OFF});
 // HR: the reception employee's direct manager is admin 4; the colleague (7) has none
 await q("insert into clinic_people.people(id,code,full_name,admin_id,status) values($1,'E1','المدير المباشر',$2,'active')",[id(91),id(4)]);
 await q("insert into clinic_people.people(id,code,full_name,admin_id,status,manager_id) values($1,'E2','موظف الاستقبال',$2,'active',$3)",[id(92),id(3),id(91)]);
 const defs=async()=>(await q("select md5(string_agg(pg_get_functiondef(p.oid)||coalesce(array_to_string(p.proacl,','),''),'' order by p.oid::regprocedure::text)) m from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance','clinic_people') and p.prokind='f'"))[0].m;
 const before=await defs();await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');

 const pats=snap.patients.map(p=>p.id);let slot=0;const start=Date.parse(today+'T00:05:00Z');
 const at=()=>new Date(start+(slot++)*300e3).toISOString();
 const book=async(p,o={})=>{await as(o.by||3);return (await cmd('book',{patient_id:pats[slot%pats.length],provider_id:pro.id,service_id:o.svc||K,starts_at:at(),source:'phone',payer_kind:'cash',same_day_ok:true,confirm_duplicate:true,...p},o.token)).id;};
 const ask=(pct,why='حالة إنسانية')=>({discount_kind:'special',discount_percent:String(pct),discount_reason:why});
 const appt=async a=>(await q('select * from clinic_reception.appointments where id=$1',[a]))[0],rel=async a=>(await q('select * from clinic_reception.line_reliefs where appointment_id=$1 order by created_at desc,id',[a]));
 const arrive=async a=>{await as(3);const v=(await cmd('arrive',{id:a})).id;return (await q("select * from clinic_reception.orders where visit_id=$1 and status<>'cancelled'",[v]))[0];};
 const ord=async o=>(await q('select * from clinic_reception.orders where id=$1',[o]))[0];
 const inbox=async n=>{await as(n);return (await db.query('select public.clinic_review_inbox() v')).rows[0].v;};
 const bell=async n=>{await as(n);return (await db.query('select public.personal_home_inbox() v')).rows[0].v.notices.map(x=>x.message);};

 // ---------- A) the ask
 let a=await book(ask(30));assert.equal((await appt(a)).discount_kind,'special');assert.equal(+(await appt(a)).discount_percent,30);assert.equal((await rel(a)).length,0,'30 % → as before, no request');
 assert.equal(+(await arrive(a)).discount,30);
 const tk=randomUUID();a=await book(ask(40),{token:tk});let r=await rel(a);
 assert.equal((await appt(a)).status,'booked');assert.equal((await appt(a)).discount_kind,null,'nothing above 30 % on the booking');assert.equal(r.length,1,'one request, though the discount is saved twice in one booking');
 assert.deepEqual([r[0].status,+r[0].percent,+r[0].gross,+r[0].amount,r[0].order_id,r[0].created_by],['pending',40,1000,400,null,id(3)]);
 const main=a;const n0=(await q('select count(*)::int n from clinic_reception.appointments'))[0].n;
 for(const [p,re] of [[ask(51),/أقصى نسبة يمكن طلبها من الحجز 50/],[ask(40,'لا'),/اكتب سبب الخصم/]])await assert.rejects(()=>book(p),re);
 await assert.rejects(()=>book(ask(40),{svc:OFF}),/عرض/);assert.equal((await q('select count(*)::int n from clinic_reception.appointments'))[0].n,n0,'a refused ask saves no half booking');
 await as(3);await assert.rejects(()=>cmd('booking_discount',{id:main,...ask(45)}),/طلب خصم قائم بنسبة 40/);
 await assert.rejects(()=>cmd('booking_discount',{id:main,discount_kind:'family'}),/اسحب الطلب أولًا/,'one discount per visit: another kind');
 await assert.rejects(()=>cmd('booking_discount',{id:main,...ask(20)}),/اسحب الطلب أولًا/);
 await cmd('booking_discount',{id:main,discount_kind:''});assert.equal((await rel(main))[0].status,'pending','saving the booking without a discount does not lose the request');
 const has=await book(ask(20));await as(3);await assert.rejects(()=>cmd('booking_discount',{id:has,...ask(40)}),/خصم مسجل بالفعل/);
 for(const kind of ['syndicate'])await assert.rejects(()=>book({discount_kind:kind,discount_percent:'40',discount_org_type:'syndicate',discount_org_name:'نقابة',discount_card_no:'123',discount_card_expiry:tm,discount_card_path:'x/y'}),/أقصى خصم/,'the union ceiling stays 30');

 // ---------- B) who decides
 const seen=async n=>{await as(n);return (await LR('pending')).items.find(i=>i.id===r[0].id);};
 let s=await seen(4);assert(s&&s.can_decide&&s.for_booking,'the direct manager');assert.deepEqual([+s.price_before,+s.price_after,s.created_by_name,s.service],[1000,600,'موظف الاستقبال','خدمة KSHF']);
 for(const n of [1,5,6])assert.equal((await seen(n)).can_decide,true);assert.equal((await seen(3)).can_decide,false);assert.equal(await seen(7),undefined);
 await assert.rejects(()=>LR('decide',{id:r[0].id,approve:true}),/الموافقة للمدير المباشر/,'a colleague cannot');
 await as(3);await assert.rejects(()=>LR('decide',{id:r[0].id,approve:true}),/أرسلته بنفسك/);
 await as(4);await assert.rejects(()=>LR('decide',{id:r[0].id,approve:false}),/سبب الرفض/);
 let d=await LR('decide',{id:r[0].id,approve:true,note:'موافق'});assert.equal(d.status,'approved');assert.equal(d.decided_by_name,'المدير المباشر');
 await as(5);d=await LR('decide',{id:r[0].id,approve:false,note:'متأخر'});assert.equal(d.status,'approved','the first decision counts');
 assert.equal((await appt(main)).discount_kind,null);
 // the direct manager: these requests only, up to 50 %, his own people only
 await as(4);assert.equal((await db.query('select 1 x')).rows[0].x,1);await db.exec('reset role');
 const can=async(n,p,who)=>{await q("select set_config('test.admin',$1,false)",[id(n)]);return (await db.query('select clinic_reception.line_relief_can_approve($1::numeric,$2::uuid) x',[p,id(who)])).rows[0].x;};
 assert.deepEqual([await can(4,50,3),await can(4,51,3),await can(4,40,7),await can(4,40,4),await can(5,50,3),await can(5,51,3),await can(1,90,3),await can(1,40,1)],[true,false,false,false,true,false,true,false]);
 await q("update clinic_people.people set status='ended' where id=$1",[id(91)]);assert.equal(await can(4,40,3),false,'a manager who left');await q("update clinic_people.people set status='active' where id=$1",[id(91)]);

 // ---------- C) arrival
 let o=await arrive(main);assert.equal(+o.discount,40);r=await rel(main);assert.equal(r[0].order_id,o.id);assert.equal(r[0].status,'approved');
 // exactly today's exceptional discount on an open visit
 const plain=await arrive(await book({}));await as(3);const t=await LR('discount_request',{order_id:plain.id,percent:40,reason:'حالة إنسانية'});await as(5);await LR('decide',{id:t.id,approve:true});
 await q("update clinic_reception.workspaces set mode='trial' where id=$1",[w]);/* the money part of this boot posts on a trial space only */
 await as(1);await cmd('execute',{id:o.id});await cmd('execute',{id:plain.id});await q("update clinic_reception.workspaces set mode='live' where id=$1",[w]);const [e1,e2]=[await ord(o.id),await ord(plain.id)];
 for(const k of ['discount','net_revenue','doctor_fee','price','status'])assert.equal(String(e1[k]),String(e2[k]),'same as today: '+k);assert.equal(+e1.net_revenue,600);assert.equal(+e1.doctor_fee,240,'40 % of the net, as today');
 // still pending at arrival: full price, then today's path
 const late=await book(ask(35));o=await arrive(late);assert.equal(+o.discount,0,'nothing is charged at an unapproved price');r=await rel(late);assert.equal(r[0].order_id,o.id);assert.equal(r[0].status,'pending');
 await as(3);const cr=await rpc('clinic_reception_collect_review',{p_workspace:w,p_patient:o.patient_id||(await appt(late)).patient_id});
 const line=cr.visits.flatMap(v=>v.services).find(x=>x.pending);assert.equal(+line.pending.percent,35,'«راجع قبل ما تحصّل» shows it');
 await as(4);d=await LR('decide',{id:r[0].id,approve:true});assert.equal(d.status,'approved','the direct manager on an open visit too');assert.equal(+(await ord(o.id)).discount,35);
 const no=await book(ask(45));r=await rel(no);await as(4);await LR('decide',{id:r[0].id,approve:false,note:'النسبة مرتفعة'});assert.equal(+(await arrive(no)).discount,0);
 // a doctor's waiver on top of an approved one: as today
 const wv=await book(ask(40));r=await rel(wv);await as(5);await LR('decide',{id:r[0].id,approve:true});o=await arrive(wv);await as(3);await assert.rejects(()=>LR('discount_request',{order_id:o.id,percent:45,reason:'طلب آخر'}),/بالفعل|خصم/);

 // ---------- D) changes to the booking
 const c1=await book(ask(40));r=await rel(c1);await as(1);await LR('decide',{id:r[0].id,approve:true});await as(7);await cmd('cancel',{id:c1,reason:'اعتذر المريض'}).catch(()=>q("update clinic_reception.appointments set status='cancelled' where id=$1",[c1]));
 r=await rel(c1);assert.equal(r[0].status,'rejected');assert.match(r[0].decision_note,/أُغلق الطلب تلقائيًا: لم يعد الحجز قائمًا/);
 const c2=await book(ask(40));await q('update clinic_reception.appointments set service_id=$1 where id=$2',[S,c2]);assert.match((await rel(c2))[0].decision_note,/تغيّرت الخدمة/);
 const c3=await book(ask(40));await q("update clinic_reception.appointments set payer_kind='contract' where id=$1",[c3]);assert.match((await rel(c3))[0].decision_note,/جهة أو تأمين/);
 const c4=await book(ask(40));const v2=(await q("insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services,to_jsonb(s)||jsonb_build_object('id',gen_random_uuid(),'version',99,'active',false))).* from clinic_reception.services s where id=$1 returning id",[K]))[0].id;
 await q('update clinic_reception.appointments set service_id=$1 where id=$2',[v2,c4]);assert.equal((await rel(c4))[0].status,'pending','a new version of the same service keeps the request');await q('update clinic_reception.appointments set service_id=$1 where id=$2',[K,c4]);
 await as(7);r=await rel(c4);await as(7);await assert.rejects(()=>LR('cancel',{id:r[0].id}),/من أرسله/);await as(3);let b=await LR('booking',{appointment_id:c4});assert.equal(b.relief.can_withdraw,true);assert.equal(+b.relief.price_after,600);
 assert.equal((await LR('cancel',{id:r[0].id})).status,'cancelled');await cmd('booking_discount',{id:c4,...ask(45)});r=await rel(c4);assert.equal(r.filter(x=>x.status==='pending').length,1,'a new request after withdrawing');
 await as(5);await LR('decide',{id:r.find(x=>x.status==='pending').id,approve:true});await as(7);b=await LR('booking',{appointment_id:c4});assert.equal(b.relief.can_withdraw,true,'an approved, unused one can be removed by reception');await LR('cancel',{id:b.relief.id});
 await as(3);await cmd('booking_discount',{id:c4,...ask(25)});assert.equal(+(await appt(c4)).discount_percent,25);

 // ---------- E) inbox + notice
 const e=await book({...ask(50),quantity:1});r=await rel(e);
 for(const n of [1,4,5,6]){const v=await inbox(n),row=v.requests.find(x=>x.id===r[0].id);assert(row,'inbox of '+n);assert.deepEqual([row.source,row.kind,row.action,+row.percent,+row.price_before,+row.price_after,row.by,row.for_booking,row.mine,row.approve_blocked],['line_relief','discount','decide',50,1000,500,'موظف الاستقبال',true,false,null]);
  assert.equal(v.counts.requests,v.requests.filter(x=>!x.mine).length);assert(v.requests.some(x=>x.source==='fin_request'),'the other rows stay');}
 for(const n of [3,7])assert(!(await inbox(n)).requests.some(x=>x.source==='line_relief'),'not an approver');
 const texts=(await bell(3)).join('\n');assert.match(texts,/خصم استثنائي 40% — خدمة KSHF \(يُطبَّق عند وصول المريض\)/);assert.match(texts,/خصم استثنائي 45%.*اترفض من المدير المباشر.*النسبة مرتفعة/);assert.match(texts,/لم يعد الحجز قائمًا/);assert.deepEqual(await bell(4),[]);
 assert((await q("select count(*)::int n from clinic_reception.audit where action in ('line_relief_discount_request','line_relief_discount_approved','line_relief_discount_rejected','line_relief_discount_cancelled','line_relief_discount_closed')"))[0].n>=12);
 const priv=(await q("select has_function_privilege('authenticated','clinic_reception.booking_relief_decide(uuid,text,jsonb,uuid,boolean)','execute') a,has_function_privilege('anon','public.clinic_review_inbox()','execute') b,has_table_privilege('authenticated','clinic_reception.booking_relief_saved_defs','select') c"))[0];assert.deepEqual(priv,{a:false,b:false,c:false});

 // ---------- F) rollback, then the whole live file
 await db.exec(RB);assert.equal(await defs(),before,'exact rollback');assert.equal((await rel(e))[0].status,'cancelled');
 await as(3);await assert.rejects(()=>book(ask(40)),/أقصى خصم على الحجز 30/);assert.equal(+(await arrive(await book(ask(30)))).discount,30);
 await db.exec("reset role;create schema if not exists auth;create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);alter table admins add column user_id uuid,add column email text,alter column id set default gen_random_uuid();alter table clinic_people.people add column if not exists created_by uuid");const out=(await db.exec(LIVE)).filter(x=>x.fields&&x.fields.some(f=>f.name==='ok')).pop().rows;for(const x of out){if(process.env.SHOW)console.log(x.n,x.ok,x.what);assert.equal(x.ok,true,x.n+' '+x.what);}assert(out.length>=10);
 assert.equal(await defs(),before,'the live file leaves nothing');
 console.log('PASS reception discount approval (SQL)');process.exit(0);
}catch(e){console.error(e.message,e.where||'',(e.stack||'').split('\n').filter(l=>/tests\//.test(l)).slice(0,3).join('\n'));process.exit(1);}
})();
