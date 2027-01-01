// ci:fast
// 20261224100000: the letter / coupon and the waiting approval case follow the booking to the new version of its service (same code). PGlite on the REAL
// chain: reception commands + payer kind + approval cases + entity kinds + booking follows service. The fault first (arrival refused, a second case), then the
// fix: letter, coupon, waiting case, rows left behind before this file, another price, another service still refused, moving, extras, dropped / closed rows,
// one case per line, a conflict or a row being edited loses nothing, rights, exact rollback, twice refused, and the live dry-run file itself.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs');
const N='20261224100000_letters_follow_service',MIG=mig(N),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/letters-follow-service-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
assert.match(MIG,/set local lock_timeout = '3s'/);assert.match(MIG,/perform public\.ro_wall_attach\(\); end if; end \$\$;\ncommit;\s*$/);
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),addD=n=>new Date(Date.parse(today)+n*864e5).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const su=async(s,a)=>{await db.exec('reset role');try{return a?(await db.query(s,a)).rows:await db.exec(s);}finally{await as(1);}},one=async(s,a)=>Object.values((await su(s,a||[]))[0]||{})[0];
 const provider=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).providers[0].id,dept='الجلدية والتجميل';
 await su(`alter table admins add column if not exists name text;alter table admins add column if not exists user_id uuid default gen_random_uuid();update clinic_reception.providers set department='${dept}' where id='${provider}'`);
 const svc=async(code,name,price)=>{const s=(await cmd('service',{code,name,department:dept,price,minutes:15,bom:[]})).id;if(PRICED[code])await su('update clinic_reception.services set pricing_service_id=$2 where id=$1',[s,PRICED[code]]);return s;};
 const PS='00000000-0000-4000-8000-0000000000cc',PK='00000000-0000-4000-8000-0000000000dd',PRICED={SES:PS,KSF:PK},LAB=(await cmd('service',{code:'LAB',name:'تحليل تجريبي',department:'التحاليل',price:300,minutes:15,bom:[]})).id;
 // availability before / after the Cairo midnight: every booking is today
 await cmd('availability',{provider_id:provider,starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});
 await db.exec('reset role');await prereq(db,{LAB});
 // the approval-cases file needs these live pieces; only their contracts matter here
 await db.exec(`alter table clinic_reception.appointments drop column payer_pending;drop function clinic_reception.approval_case_drop(uuid,uuid,uuid,text);
  create table if not exists public.admin_extra_roles(admin_id uuid,role text);create function public.money_scope() returns text language sql stable as $$select 'all'$$;create function public.can_see_branch(uuid) returns boolean language sql stable as $$select true$$;
  create function clinic_finance.allowed(text) returns boolean language sql stable as $$select false$$;create table clinic_finance.doctor_payouts(id uuid primary key,doctor_key text,status text);create table clinic_finance.desk_payout_rx(payout_id uuid,rx_invoice_id uuid,doctor_key text,fee numeric);
  create function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path=pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'credit_note', 'claim_correction', 'visit_edit')
$$;
  create function clinic_reception.credit_free(uuid,uuid) returns numeric language sql stable as $$select 0::numeric$$;create function clinic_reception.order_patient_estimate(uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.check_money_reference(uuid,text,text,text,uuid) returns void language sql stable as $$select$$;create function clinic_reception.doctor_reduction(uuid,numeric,numeric) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;create function clinic_reception.admin_name(uuid) returns text language sql stable as $$select 'موظف'::text$$;
  create table clinic_reception.appointment_extra_lines(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,service_id uuid,added_order_id uuid);
  alter table clinic_reception.requests drop constraint requests_kind_check;alter table clinic_reception.requests add constraint requests_kind_check check (kind in ('claim_correction','credit_note','refund','service_void','visit_edit','waste'));
  create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;
  alter table clinic_reception.services add column if not exists placeholder boolean not null default false;
  insert into storage.objects values('booking-discount-cards','approvals/t.jpg');insert into public.pricing_services(id,name) values('${PS}','جلسة تجريبية'),('${PK}','كشف تجريبي');`);
 await db.exec(mig('20261213100000_rcm_approval_cases'));await db.exec(mig('20261213200000_rcm_approval_case_json_volatile'));
 // approval_case_start as it is today: its own two patches of 20261214280000 / 20261215140000, taken from those files
 // (this harness' commands run in its trial workspace only, so here it counts as the live one)
 await db.exec("create function clinic_reception.ws_is_live(p_workspace uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$select exists(select 1 from clinic_reception.workspaces w where w.id=p_workspace)$$");
 {const m=mig('20261215140000_practice_finance_guards').match(/'clinic_reception\.approval_case_start\(uuid,uuid,uuid,text\)',\s*\$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$/);
  const d=(await db.query("select pg_get_functiondef('clinic_reception.approval_case_start(uuid,uuid,uuid,text)'::regprocedure) d")).rows[0].d;assert.equal(d.split(m[1]).length,2);await db.exec(d.split(m[1]).join(m[2]));}
 await db.exec(mig('20261222100000_entity_kinds'));
 await db.exec(mig('20261205480000_package_same_service_code').match(/create function clinic_reception\.same_service_code[\s\S]*?\$\$;/)[0]+'revoke all on function clinic_reception.same_service_code(uuid,uuid) from public,anon,authenticated;');
 await db.exec(mig('20261223330000_booking_follows_service'));
 if(process.env.DEFS)fs.writeFileSync(process.env.DEFS,JSON.stringify((await db.query("select proname,prosrc from pg_proc where proname in ('payer_quote','approval_case_start','approval_case_order')")).rows));

 // ---------- fake entity, contract and price list
 const ENT=await one("insert into public.contracting_entities(name,entity_type,category,entity_kind) values('شركة تأمين تجربة','other','insurance','contracted') returning id"),CON=await one("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2) returning id",[ENT,addD(-5)]);
 const list=await one("insert into clinic_prices.lists(name,status,mode,contract_id,valid_from,valid_to) values('قايمة تجربة','active','fixed',$1,$2,$3) returning id",[CON,addD(-5),addD(60)]);await su('insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,450),($1,$3,100)',[list,PS,PK]);
 let n=0,slot=-15;const next=()=>{slot+=15;assert(slot<1395);return today+'T'+String(Math.floor(slot/60)).padStart(2,'0')+':'+String(slot%60).padStart(2,'0')+':00Z';};
 const pat=async()=>{n++;const a=await one('insert into public.patients(id) values(gen_random_uuid()) returning id');return one("insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values($1,$2,$3,'مريض تجربة','01000000000',$4) returning id",[w,a,'LF'+n,id(1)]);};
 const book=async(s,x={},p)=>(await cmd('book',{patient_id:p||await pat(),provider_id:provider,service_id:s,starts_at:next(),same_day_ok:true,...x})).id;
 const letter=(x={})=>({payer_kind:'contract',payer_mode:'letter',payer_entity_id:ENT,payer_doc_no:'L-'+(++n),payer_valid_until:addD(5),payer_total:'360',payer_claim:'180',...x}),coupon=()=>({payer_kind:'contract',payer_mode:'coupon',payer_entity_id:ENT,payer_doc_no:'C-'+(++n),payer_claim:'10'});
 const wait={payer_kind:'contract',payer_contract_id:CON,payer_coupon_no:'K-1',payer_pending:true};
 const at=a=>one('select service_id from clinic_reception.appointments where id=$1',[a]),let_=a=>su('select id,service_id,order_id,total,claim,dropped_at from clinic_reception.entity_letters where appointment_id=$1 order by created_at',[a]),cases=a=>su('select id,service_id,order_id,status from clinic_reception.approval_cases where appointment_id=$1 order by case_no',[a]);
 const arrive=a=>cmd('arrive',{id:a}),order=a=>su('select o.* from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=$1 order by o.created_at',[a]).then(r=>r[0]);
 const caseOrder=c=>one('select clinic_reception.approval_case_order($1)',[c]),start=(a,o)=>one("select clinic_reception.approval_case_start($1,$2,$3,'test')",[a,o,id(1)]);
 const back=(a,s,c)=>su(`update clinic_reception.${c?'approval_cases':'entity_letters'} set service_id=$2 where appointment_id=$1`,[a,s]);   // as a row left behind before this file
 const passed=async(a,total,claim)=>{await arrive(a);const o=await order(a),l=(await let_(a)).find(x=>!x.dropped_at);assert.equal(+o.price,total,'order price = letter total');assert.equal(+o.discount,0);assert.equal(l.order_id,o.id,'letter tied to the line');
  const q=(await su('select snapshot from clinic_reception.order_quotes where order_id=$1',[o.id]))[0].snapshot;assert.deepEqual([+q.letter_total,+q.letter_claim],[total,claim]);
  await cmd('execute',{id:o.id});const c=(await su('select c.amount,i.amount total from clinic_reception.invoices i join clinic_reception.claims c on c.invoice_id=i.id where i.order_id=$1',[o.id]))[0];assert.deepEqual([+c.total,+c.amount],[total,claim],'claim right');return o;};
 const sigs=()=>su("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') and p.prokind='f' union all select c.oid::regclass::text,c.relkind::text,c.relacl::text from pg_class c where c.relnamespace='clinic_reception'::regnamespace and c.relkind in ('r','i') order by 1",[]);
 const amounts=()=>su('select (select md5(string_agg(id::text||total||claim||doc_no,$1 order by id)) from clinic_reception.entity_letters) l,(select md5(string_agg(id::text||status||coalesce(payer_share::text,$1)||coalesce(cash_amount::text,$1)||temp_paid,$1 order by id)) from clinic_reception.approval_cases) c',[',']);

 // ================= the fault today
 const SES='جلسة تجريبية',KS='كشف تجريبي';let s=await svc('SES',SES,800),k=await svc('KSF',KS,100);
 // running a service needs an agreed doctor share
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 for(const c of ['SES','KSF']){const g=(await cmd('agreement',{provider_id:provider,service_code:c,rate:20,deduct_material_cost:false,from:addD(-1),to:'2030-01-01',reference:'AG-'+c})).id;await as(2);await cmd('agreement_review',{id:g,approve:true});await as(1);}
 const f1=await book(s,letter()),f2=await book(k,coupon()),f3=await book(s,wait),s0=s,k0=k;
 assert.equal((await cases(f3)).length,1);
 s=await svc('SES',SES,800);k=await svc('KSF',KS,100);
 for(const [a,o,v] of [[f1,s0,s],[f2,k0,k]]){assert.equal(await at(a),v,'the booking moved');assert.equal((await let_(a))[0].service_id,o,'its letter stayed');await assert.rejects(()=>arrive(a),/متسجل على خدمة تانية/,'the fault: arrival refused');}
 await arrive(f3);const c3=(await cases(f3))[0],o3=await order(f3);assert.equal(await caseOrder(c3.id),null,'the fault: the case does not find its line');
 await db.exec('begin');const second=await start(f3,o3.id);assert.notEqual(second,c3.id,'the fault: a second case');await db.exec('rollback');await as(1);

 // ================= apply; twice refused
 const before=await sigs(),am0=await amounts();await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await as(1);
 assert.deepEqual(await amounts(),am0);assert.equal((await let_(f1))[0].service_id,s0,'applying touches no row');
 // (d) left behind before this file: arrival passes, the same case takes the line
 await passed(f1,360,180);await passed(f2,100,10);
 assert.equal(await caseOrder(c3.id),o3.id);assert.equal(await start(f3,o3.id),c3.id,'the same case');{const c=await cases(f3);assert.equal(c.length,1);assert.equal(c[0].order_id,o3.id);}
 // left behind, booking only (no line yet): choosing the approval again keeps the one case
 {const a=await book(s,wait),c=(await cases(a))[0].id,o=s;s=await svc('SES',SES,800);await back(a,o,true);await cmd('set_payer',{id:a,...wait});const r=(await cases(a)).filter(x=>x.status==='cash_temporary');assert.deepEqual(r.map(x=>x.id),[c]);}

 // (a) (b) (c): the version is written after the booking
 const a1=await book(s,letter()),b1=await book(k,coupon()),c1=await book(s,wait),cid=(await cases(c1))[0].id;
 // (h) a dropped letter and a cancelled case of the same bookings stay where they are
 const h1=await book(s,letter());await cmd('set_payer',{id:h1,...letter()});const h2=await book(s,wait);await cmd('set_payer',{id:h2,payer_kind:'cash'});const s1=s;
 const am1=await amounts();s=await svc('SES',SES,800);k=await svc('KSF',KS,100);assert.deepEqual(await amounts(),am1,'no amount or status changed');
 assert.equal((await let_(a1))[0].service_id,s);assert.equal((await let_(b1))[0].service_id,k);assert.equal((await cases(c1))[0].service_id,s);
 {const l=await let_(h1);assert.equal(l.length,2);for(const x of l)assert.equal(x.service_id,x.dropped_at?s1:s);const c=await cases(h2);assert.deepEqual([c[0].status,c[0].service_id],['cancelled',s1]);assert.equal(await at(h2),s);}
 assert.equal((await let_(f1))[0].service_id,s0,'a letter tied to a line stays');
 await passed(a1,360,180);await passed(b1,100,10);
 {await arrive(c1);const o=await order(c1);const j=await rpc('clinic_reception_approval',{p_workspace:w,p_action:'start',p_payload:{appointment_id:c1,order_id:o.id},p_token:randomUUID()});assert.equal(j.order_id,o.id);let c=await cases(c1);assert.equal(c.length,1,'no second case');assert.deepEqual([c[0].id,c[0].order_id],[cid,o.id]);
  // … and registering the approval is on that line, at the contract price
  await rpc('clinic_reception_approval',{p_workspace:w,p_action:'record',p_payload:{case_id:cid,auth_ref:'MN-1',coverage_percent:80,proof_path:'approvals/t.jpg'},p_token:randomUUID()});
  c=(await su('select status,order_id,cash_amount,contract_amount,payer_share from clinic_reception.approval_cases where id=$1',[cid]))[0];assert.deepEqual([c.status,c.order_id,+c.cash_amount,+c.contract_amount,+c.payer_share],['recorded',o.id,800,450,360]);}

 // (e) another price: the booking keeps its version, the letter still matches
 {const a=await book(s,letter()),c=await book(s,wait),old=s;s=await svc('SES',SES,900);assert.equal(await at(a),old);assert.equal((await let_(a))[0].service_id,old);assert.equal((await cases(c))[0].service_id,old);
  // (g) moved to another time: still its own version; paying again while moving (which writes the paper on the new version) still passes
  const mv=(b,x={})=>cmd('reschedule',{id:b,provider_id:provider,starts_at:next(),same_day_ok:true,...x});
  await mv(a);assert.equal(await at(a),old);await mv(c,wait);assert.equal(await at(c),old);assert.equal((await cases(c)).filter(x=>x.status==='cash_temporary').length,1,'no second case');
  await passed(a,360,180);await arrive(c);assert.equal(await caseOrder((await cases(c)).find(x=>x.status==='cash_temporary').id),(await order(c)).id);
  const p=await book(s,letter()),o=s;s=await svc('SES',SES,950);await mv(p,letter());assert.equal(await at(p),o);assert.equal((await let_(p)).find(x=>!x.dropped_at).service_id,s);await passed(p,360,180);}
 // (g) same price, still on the old version: moving takes both
 {const g=await book(s,letter()),g2=await book(s,wait),old=s;s=await svc('SES',SES,950);for(const a of [g,g2])await su('update clinic_reception.appointments set service_id=$2 where id=$1',[a,old]);await back(g,old);await back(g2,old,true);
  await cmd('reschedule',{id:g,provider_id:provider,service_id:old,starts_at:next(),same_day_ok:true});assert.deepEqual([await at(g),(await let_(g))[0].service_id],[s,s]);await arrive(g2);assert.deepEqual([await at(g2),(await cases(g2))[0].service_id],[s,s],'at arrival too');await passed(g,360,180);}
 // (f) a letter on a really different service: refused, same message
 {const x=await svc('OTH','خدمة تانية',800),a=await book(s,letter());await back(a,x);await assert.rejects(()=>arrive(a),e=>/^الجواب \/ الكوبون متسجل على خدمة تانية — راجع طريقة الدفع$/.test(e.message));
  const c=await book(s,wait);await back(c,x,true);await arrive(c);const o=await order(c),cs=(await cases(c))[0];assert.equal(await caseOrder(cs.id),null);assert.notEqual(await start(c,o.id),cs.id);}
 // the very same version wins, and a line never takes the case of another line
 {const a=await book(s,wait),old=s,main=(await cases(a))[0].id;s=await svc('SES',SES,970);assert.equal(await at(a),old);await arrive(a);const o=await order(a);
  await cmd('order_add',{visit_id:o.visit_id,provider_id:provider,service_id:s,quantity:1,confirm_duplicate:true});const extra=await one('select id from clinic_reception.orders where visit_id=$1 and service_id=$2',[o.visit_id,s]);
  assert.equal(await caseOrder(main),o.id);const c2=await start(a,extra);assert.notEqual(c2,main,'the other line gets its own case');assert.equal(await start(a,o.id),main);assert.deepEqual((await cases(a)).map(x=>x.order_id),[o.id,extra]);
  const l=await book(s,letter());const l1=(await let_(l))[0].id;await su("insert into clinic_reception.entity_letters(workspace_id,entity_id,contract_id,mode,doc_no,doc_key,valid_until,total,claim,patient_id,appointment_id,service_id,created_by,created_at) select workspace_id,entity_id,contract_id,mode,'Z','ZZ',valid_until,500,1,patient_id,appointment_id,$2,created_by,created_at-interval '1 day' from clinic_reception.entity_letters where id=$1",[l1,old]);
  await arrive(l);assert.equal((await let_(l)).find(x=>x.id===l1).order_id,(await order(l)).id,'exact version first');}
 // a case already waiting on the new version: nothing is lost, the booking stays, the price update passes. Then two cases never claim one line
 {const a=await book(s,wait),old=s;
  await su(`create function clinic_reception._twin() returns trigger language plpgsql as $$begin insert into clinic_reception.approval_cases(workspace_id,branch_id,patient_id,appointment_id,service_id,created_by) select workspace_id,branch_id,patient_id,appointment_id,new.id,created_by from clinic_reception.approval_cases where appointment_id='${a}';return null;end$$;
   create trigger _twin after insert on clinic_reception.services for each row execute function clinic_reception._twin()`);
  const l=await book(s,letter());s=await svc('SES',SES,970);await su('drop trigger _twin on clinic_reception.services;drop function clinic_reception._twin()');
  assert.equal(await at(a),old,'the booking stays as it was');assert.deepEqual((await cases(a)).map(x=>[x.service_id,x.status]),[[old,'cash_temporary'],[s,'cash_temporary']]);assert.equal(await at(l),s,'the other booking moved');assert.equal((await let_(l))[0].service_id,s);
  await arrive(a);const o=await order(a),cs=await cases(a);const got=[];for(const c of cs)got.push(await caseOrder(c.id));assert.equal(got.filter(x=>x===o.id).length,1,'one case only for the line');}
 // a guard on the letter: the booking and its letter stay together, others move
 {const a=await book(s,letter()),b=await book(s,letter()),old=s;await su(`create function clinic_reception._no() returns trigger language plpgsql as $$begin if old.appointment_id='${a}' then raise exception 'no';end if;return new;end$$;create trigger _no before update of service_id on clinic_reception.entity_letters for each row execute function clinic_reception._no()`);
  s=await svc('SES',SES,970);assert.deepEqual([await at(a),(await let_(a))[0].service_id,await at(b),(await let_(b))[0].service_id],[old,old,s,s]);await su('drop trigger _no on clinic_reception.entity_letters;drop function clinic_reception._no()');await passed(a,360,180);}
 // extras: what sits on the extra service goes with it, never what belongs to the booked service
 {const x=await svc('EXT','إضافية تجربة',50),a=await book(s,letter());await back(a,x);const b=await book(x,letter());
  await su('insert into clinic_reception.appointment_extra_lines(workspace_id,appointment_id,service_id) values($1,$2,$4),($1,$3,$4)',[w,a,b,x]);
  await su(`create function clinic_reception._no() returns trigger language plpgsql as $$begin if old.id='${b}' then raise exception 'no';end if;return new;end$$;create trigger _no before update of service_id on clinic_reception.appointments for each row execute function clinic_reception._no()`);
  const x2=await svc('EXT','إضافية تجربة',50);await su('drop trigger _no on clinic_reception.appointments;drop function clinic_reception._no()');
  assert.deepEqual((await su('select distinct service_id from clinic_reception.appointment_extra_lines where appointment_id=any($1)',[[a,b]])).map(r=>r.service_id),[x2]);
  assert.equal((await let_(a))[0].service_id,x2);assert.deepEqual([await at(b),(await let_(b))[0].service_id],[x,x],'the booked one keeps its letter');}

 // (i) rights, exact rollback, again
 for(const f of ['booking_papers_follow(uuid,uuid,uuid)','booking_follow_service(uuid,text,uuid)','payer_quote(uuid,uuid)','approval_case_start(uuid,uuid,uuid,text)','approval_case_order(uuid)'])for(const r of ['anon','authenticated'])assert.equal(await one('select has_function_privilege($1,$2,$3)',[r,'clinic_reception.'+f,'execute']),false,f);
 for(const r of ['anon','authenticated'])assert.equal(await one("select has_table_privilege($1,'clinic_reception.letters_follow_saved_defs','select')",[r]),false);
 {const now=new Map((await sigs()).map(r=>[r.n,r]));for(const r of before)assert.equal(now.get(r.n)?.a,r.a,'rights of '+r.n);}
 await db.exec('reset role');await db.exec(RB);assert.deepEqual(await sigs(),before,'exact rollback');await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/مش متطبّق/);await db.exec('rollback');
 // a changed text → nothing is applied
 await db.exec('begin');await db.exec((await db.query("select pg_get_functiondef('clinic_reception.approval_case_order(uuid)'::regprocedure) d")).rows[0].d.replace('order by o.created_at, o.id limit 1','order by o.id limit 1'));await db.exec('commit');const ch=await sigs();await db.exec('reset role');
 await assert.rejects(()=>db.exec(MIG),/لقيتها 0 مرة/);await db.exec('rollback');assert.deepEqual(await sigs(),ch,'nothing applied');await db.exec('reset role');
 await db.exec((await db.query("select pg_get_functiondef('clinic_reception.approval_case_order(uuid)'::regprocedure) d")).rows[0].d.replace('order by o.id limit 1','order by o.created_at, o.id limit 1'));assert.deepEqual(await sigs(),before);
 await db.exec('reset role');await db.exec(MIG);await db.exec(RB);
 // the live dry-run file itself, on this data as a live workspace
 await db.exec(`update clinic_reception.workspaces set mode='live' where id='${w}'`);
 const rowsBefore=await su('select md5(string_agg(t::text,$1 order by t::text)) from (select id,service_id from clinic_reception.appointments union all select id,service_id from clinic_reception.entity_letters union all select id,service_id from clinic_reception.approval_cases union all select id,id from clinic_reception.services) t',[',']);
 await db.exec('reset role');const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr);assert(lr.length>=12);for(const r of lr)assert.equal(r.ok,true,r.chk+' '+r.detail);
 assert.deepEqual(await su('select md5(string_agg(t::text,$1 order by t::text)) from (select id,service_id from clinic_reception.appointments union all select id,service_id from clinic_reception.entity_letters union all select id,service_id from clinic_reception.approval_cases union all select id,id from clinic_reception.services) t',[',']),rowsBefore,'nothing kept');assert.deepEqual(await sigs(),before);
 console.log('PASS letters follow the service: letter, coupon and waiting case move with the booking, rows left behind pass at arrival, another price, another service refused, moving, extras, dropped / closed untouched, conflicts lose nothing, rights, exact rollback, live dry-run file.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,400),(e.stack||'').split('\n').filter(x=>x.includes('letters-follow')).join(' '));process.exitCode=1;}finally{await db.close();}})();
