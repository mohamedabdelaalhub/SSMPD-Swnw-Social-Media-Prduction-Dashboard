// ci:fast
// «مرضى محتاجين رد» (20261224210000 + reception-shift-replies.js): the real list + the real reception screen + the real server functions (PGlite),
// LIVE workspace, role RECEPTION with her own open shift (rules 9 / 10). Every button is pressed: افتح القايمة · جه → حصّل (opens the usual
// «تسجيل تحصيل» with this patient and amount) · ماجاش → رجّعها · اتأجل → اليوم/الساعة → احفظ / رجوع · ✕ · Esc · جرّب تاني.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');const R=f=>fs.readFileSync(f,'utf8');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls','reception_follow_ups']);
 const cairo=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t),day=cairo(new Date()),yday=cairo(Date.now()-864e5);
 const ws=await rpc('clinic_reception_bootstrap'),cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:randomUUID()});
 const sql=async(q,p)=>{await db.exec('reset role');const r=(await db.query(q,p)).rows;await as(3);return r;};
 await db.exec('reset role');
 await db.exec("alter table admins add column name text, add column email text;create table admin_extra_roles(admin_id uuid,role text);");
 await db.exec(R('supabase/migrations/20261204090000_pay_before_after_service.sql'));await db.exec(R('supabase/migrations/20261205100000_collect_at_arrival.sql'));
 await db.exec("alter table clinic_reception.outbox add column if not exists payload jsonb not null default '{}';alter table clinic_reception.appointments add column if not exists service_later boolean not null default false,add column if not exists device_id uuid,add column if not exists package_id uuid,add column if not exists package_visit_no int;"+
  "do $$begin if to_regprocedure('clinic_reception.today()') is null then create function clinic_reception.today() returns date language sql stable as 'select (now() at time zone ''Africa/Cairo'')::date';end if;end$$;"+
  "do $$begin if to_regprocedure('clinic_reception.business_day(timestamptz)') is null then create function clinic_reception.business_day(p_at timestamptz) returns date language sql stable as 'select ((p_at at time zone ''Africa/Cairo'')-interval ''4 hours'')::date';end if;end$$;"+
  "create table if not exists clinic_reception.follow_up_uses(appointment_id uuid primary key,follow_up_id uuid,status text,updated_at timestamptz);create table if not exists public.lead_attempts(id uuid,lead_id uuid,attempt_date timestamptz,notes text);");
 await db.exec(R('tests/fixtures/journey-backend.sql'));await db.exec(R('supabase/migrations/20261103_reception_journey_action_permissions.sql'));await db.exec(R('supabase/migrations/20261121220000_journey_mistaken_undo.sql'));
 const cap=R('supabase/live-capture/20261107_public_a.sql'),i0=cap.indexOf('CREATE OR REPLACE FUNCTION public.clinic_reception_journey_reschedule(');await db.exec(cap.slice(i0,cap.indexOf('CREATE OR REPLACE FUNCTION public.clinic_reception_journey_snapshot(')));
 await db.exec(R('supabase/migrations/20261224210000_shift_replies.sql'));
 await db.exec('grant execute on all functions in schema public to authenticated');
 await as(1);const s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day}),provider=s.providers[0].id,pat=s.patients[0].id,svc=s.services.find(x=>x.code==='CONSULT'),price=+svc.price;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-SR'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 const tomorrow=cairo(Date.now()+864e5);await cmd('availability',{provider_id:provider,starts_at:tomorrow+'T08:00:00Z',ends_at:tomorrow+'T10:00:00Z'});
 await sql("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await sql("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await sql("update clinic_reception.workspaces set mode='live' where id=$1",[ws]);
 const regs=await sql('select id from clinic_reception.registers where workspace_id=$1 limit 1',[ws]),reg=regs.length?regs[0].id:(await sql("insert into clinic_reception.registers(workspace_id,name,direction) values($1,'درج','both') returning id",[ws]))[0].id;
 await sql("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,opened_at) values($1,$2,$3,now()-interval '3 hours')",[ws,reg,id(3)]);
 // booked 50, 40, 30 minutes ago; the screen works by Cairo day, so the times are never pushed into yesterday
 const past=async m=>(await sql("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,created_by) values($1,$2,$3,$4,now()-make_interval(mins=>$5),now()-make_interval(mins=>$5-5),$6) returning id",[ws,pat,provider,svc.id,m,id(1)]))[0].id;
 const a1=await past(50),a2=await past(40),a3=await past(30),st=async a=>(await sql('select status,starts_at from clinic_reception.appointments where id=$1',[a]))[0];

 const dom=new JSDOM('<button data-goto="reception_services"></button><div id="home"></div><main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,errors=[];if(process.env.FAKE_NOW)w.Date=Date;/* the page follows the fixed clock of shift-replies-midnight-ui.cjs */Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 const me={id:id(3),role:'reception'},toasts=[];w.SSMPDAuth={currentAdmin:me};w.SSMPDToast={show:m=>toasts.push(m)};
 w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.includes('reception')};
 let fail=null,down=null;const calls=[],run=(n,a)=>{calls.push([n,a&&a.p_action,a&&a.p_token]);if(down===n)return Promise.reject(new Error('الاتصال اتقطع'));if(fail===n){fail=null;return Promise.reject(new Error('الاتصال اتقطع'));}if(n==='clinic_reception_finish_check')return Promise.resolve({missing:[]});if(n==='clinic_reception_shift_reminder')return Promise.resolve({state:'open',opened_at:new Date(Date.now()-3*3600e3).toISOString()});return rpc(n,a);};
 w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
  receptionCommand:(p_workspace,p_action,p_payload,p_token)=>rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}),client:{rpc:(n,a)=>run(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))}};
 const lazy=[],load=f=>w.eval(R('assets/js/'+f+'.js'));w.SSMPDLazy={css:()=>Promise.resolve(),script:l=>{l.forEach(u=>{const f=u.split('?')[0].replace(/^assets\/js\/|\.js$/g,'');lazy.push(f);if(f==='reception/reception-shift-replies'&&!w.SSMPDShiftReplies)load(f);});return Promise.resolve();}};
 for(const f of ['reception/reception-minicards','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-visit-supplies','reception/reception-owed','reception/arrival-collect','reception/reception-arrived-collect','reception/reception-workspace','reception/reception-drawer'])load(f);
 const $=q=>w.document.querySelector(q),wait=async(f,why)=>{for(let n=0;n<800;n++){const v=await f();if(v)return v;await new Promise(r=>setTimeout(r,10));}throw Error('timeout '+why+': '+toasts.join(' / ')+' '+w.document.body.textContent.slice(-500));};
 const row=a=>$('[data-sr-row="'+a+'"]'),press=(q,h)=>{const b=(h||w.document).querySelector(q);assert(b,'missing '+q);assert(!b.disabled,'disabled '+q);b.click();},title=()=>$('#sr-t').textContent;
 $('[data-goto]').onclick=()=>w.SSMPDReception.render($('#root'));

 // the card in «درجي», with today's shift close (the simple-shifts switch is off): the hand-over tile is there and untouched
 await w.SSMPDReceptionDrawer.mountHome($('#home'));await wait(()=>$('[data-sr-card]'),'card');
 assert.equal($('[data-sr-count]').textContent,'3 مرضى');assert.match($('[data-sr-card]').textContent,/ميعادهم عدّى ومحدش سجّل جم ولا لأ[\s\S]*التسليم شغّال عادي حتى لو القايمة لسه فيها أسماء/);assert($('[data-rd="end"]')&&!$('[data-rd="end"]').disabled);
 press('[data-sr-open]');await wait(()=>row(a3),'rows');assert.equal(title(),'مرضى محتاجين رد (3)');assert.deepEqual([...row(a1).querySelectorAll('.calm-acts button')].map(b=>b.textContent),['جه','ماجاش','اتأجل']);

 // «جه»: a lost connection first, then the same token again → one visit; the amount is the server's
 fail='clinic_reception_shift_replies';press('[data-sr-came]',row(a1));await wait(()=>!row(a1).querySelector('[data-sr-err]').hidden,'error shown');assert.equal((await st(a1)).status,'booked');
 press('[data-sr-came]',row(a1));await wait(()=>row(a1).querySelector('[data-sr-collect]'),'collect button');
 const came=calls.filter(c=>c[1]==='came');assert.equal(came.length,2);assert.equal(came[0][2],came[1][2],'the retry sends the same token');
 assert.equal((await st(a1)).status,'arrived');assert.equal(row(a1).querySelector('.calm-word').textContent,'جه');assert.equal(title(),'مرضى محتاجين رد (2)');
 const amt=price.toLocaleString('en-US');assert(row(a1).textContent.includes('لسه متحصّلش منه '+amt)&&row(a1).querySelector('[data-sr-collect]').textContent==='حصّل '+amt+' ج.م',row(a1).textContent);

 // «ماجاش» → «رجّعها، دوست غلط»
 press('[data-sr-no]',row(a2));await wait(()=>row(a2).querySelector('[data-sr-undo]'),'no-show');assert.equal((await st(a2)).status,'no_show');assert.match(row(a2).textContent,/ماجاش[\s\S]*اتسجّل دلوقتي/);assert.equal(title(),'مرضى محتاجين رد (1)');
 press('[data-sr-undo]',row(a2));await wait(()=>row(a2).querySelector('[data-sr-came]'),'undone');assert.equal((await st(a2)).status,'booked');assert.equal(title(),'مرضى محتاجين رد (2)');
 // closed and opened again: my own «ماجاش» can still be taken back
 press('[data-sr-no]',row(a2));await wait(()=>row(a2).querySelector('[data-sr-undo]'),'no-show again');press('[data-sr-x]');assert(!$('[data-sr-sheet]'));
 await wait(()=>$('[data-sr-count]')&&$('[data-sr-count]').textContent==='مريض واحد','card follows');press('[data-sr-open]');await wait(()=>row(a2)&&row(a2).querySelector('[data-sr-undo]'),'still listed');assert.match(row(a2).textContent,/اتسجّل في ورديتك/);assert.equal(row(a1),null);

 // «اتأجل»: رجوع, a day without times, then a day with times
 press('[data-sr-move]',row(a3));const f=()=>$('[data-sr-day]'),t=()=>$('[data-sr-time]');assert.equal(f().value,day);press('[data-sr-back]');assert(!f()&&!$('[data-sr-body]').hidden);press('[data-sr-move]',row(a3));press('[data-sr-home]');assert(!f()&&$('[data-sr-sheet]'),'the arrow goes back to the list');assert(row(a3).querySelector('[data-sr-came]'));
 press('[data-sr-move]',row(a3));await wait(()=>/مفيش مواعيد فاضية/.test($('[data-sr-new]').textContent),'no free time today');assert($('[data-sr-save]').disabled);
 f().value=tomorrow;f().dispatchEvent(new w.Event('change'));await wait(()=>t().options.length>1,'free times');t().value=t().options[1].value;t().dispatchEvent(new w.Event('change'));press('[data-sr-save]');
 await wait(()=>/الميعاد الجديد:/.test(row(a3).textContent),'moved');const m=await st(a3);assert.equal(m.status,'booked');assert.equal(new Date(m.starts_at).toISOString(),tomorrow+'T08:00:00.000Z');
 assert.match(row(a3).textContent,/اتأجل[\s\S]*الميعاد الجديد: \S+ \d{1,2}:\d{2}/);assert(!/[٠-٩]/.test(row(a3).querySelector('p').textContent),'digits 0-9');assert.equal(title(),'مرضى محتاجين رد (0)');
 w.document.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert(!$('[data-sr-sheet]'),'Esc closes');await wait(()=>!$('[data-sr-card]'),'nobody left → no card');

 // «حصّل»: the booking opens on its day and the usual collect window comes with this patient and this amount
 const a4=await past(20);w.SSMPDShiftReplies.reset();await w.SSMPDReceptionDrawer.mountHome($('#home'));await wait(()=>$('[data-sr-open]'),'card again');press('[data-sr-open]');await wait(()=>row(a4),'a4');press('[data-sr-came]',row(a4));await wait(()=>row(a4).querySelector('[data-sr-collect]'),'due');
 const shown=row(a4).querySelector('[data-sr-collect]').textContent.replace(/[^\d.]/g,'').replace(/\.$/,'');press('[data-sr-collect]',row(a4));assert(!$('[data-sr-sheet]'),'the list closes first');
 await wait(()=>$('[data-guide-skip]'),'first-visit guide');$('[data-guide-skip]').click();const form=await wait(()=>{const f=$('.rx-modal form');return f&&f.elements.patient_id&&f;},'collect window');assert.equal(form.elements.patient_id.value,pat);assert.equal(+form.elements.amount.value,+shown);assert.equal(+(await sql('select count(*) n from clinic_reception.payments'))[0].n,0,'nothing is collected by opening it');$('.rx-modal').remove();

 // a read error: no card at all, and inside the list a message with «جرّب تاني»
 await past(10);w.SSMPDShiftReplies.reset();down='clinic_reception_shift_replies';await w.SSMPDReceptionDrawer.mountHome($('#home'));await new Promise(r=>setTimeout(r,150));assert(!$('[data-sr-card]'));assert($('[data-rd="end"]'),'the hand-over is still there');
 w.SSMPDShiftReplies.open();await wait(()=>$('[data-sr-again]'),'read error');down=null;press('[data-sr-again]');await wait(()=>$('[data-sr-came]'),'read again');press('[data-sr-x]');
 assert(lazy.includes('reception/reception-shift-replies'));assert.deepEqual(errors,[]);
 console.log('PASS مرضى محتاجين رد: card, جه + حصّل, ماجاش + رجّعها, اتأجل, ✕ / Esc, read error — as reception on the live workspace.');process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
