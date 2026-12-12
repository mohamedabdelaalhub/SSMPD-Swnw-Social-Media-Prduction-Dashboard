// ci:fast
// «تنبيه النظام» (mig 20261209200000) — rules 9 / 10 with the REAL bell (personal-home.js) and the REAL database functions (PGlite):
// the WhatsApp agent's door (system_alert_notify, service_role) fans a «bridge_down» out, then each role opens its own bell:
//  - super_admin / financial_manager / accountant: «⚠️ تنبيه النظام: …» with ⚠️ + unread dot; click → personal_home_read +
//    app.js route 'sys_alert' → SSMPDSystemAlerts.open(id) → system_alert_notice (the real RPC, own only, marks read) → the window
//    (what / when / since when / what to do), ✕ / «تمام» / Esc close it; «bridge_up» shows ✅ and the recovery window;
//  - reception: no system alert in the bell;
//  - live: a realtime INSERT on system_alert_notices for this user refreshes the bell.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const wait=(ms=30)=>new Promise(r=>setTimeout(r,ms));
const A=n=>'00000000-0000-4000-8000-00000000000'+n;
(async()=>{
 const app=fs.readFileSync('assets/js/app.js','utf8');
 assert.match(app,/if\(type==='sys_alert'\)\{if\(window\.SSMPDSystemAlerts\)window\.SSMPDSystemAlerts\.open\(id\);return;\}/,'app.js routes the bell click');
 assert.deepEqual(JSON.parse(fs.readFileSync('assets/index/system-alert-notices.js.json','utf8')),{src:'assets/js/system-alert-notices.js',after:'reception-decision-notices.js'},'loaded on every page');
 const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to anon,authenticated,service_role;
  create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.me',true),'')::uuid$$;grant execute on function public.my_admin_id() to authenticated;
  create table public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));grant select,insert on public.personal_notice_reads to authenticated;
  create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('notices','[]'::jsonb,'unread',0,'limited',false)$$;grant execute on function public.personal_home_inbox() to authenticated;
  insert into public.admins values('${A(1)}','SA','super_admin',true),('${A(2)}','FM','financial_manager',true),('${A(3)}','ACC','accountant',true),('${A(4)}','REC','reception',true);`);
 await db.exec(fs.readFileSync('supabase/migrations/20261209200000_system_alert_notices.sql','utf8'));
 const svc=async(k,m)=>{await db.exec('set role service_role');try{return (await db.query('select public.system_alert_notify($1,$2) v',[k,m])).rows[0].v;}finally{await db.exec('reset role');}};
 assert.equal((await svc('bridge_down','الربط مع ماسا واقع من 10 دقايق')).sent,3);
 const roles={super_admin:1,financial_manager:2,accountant:3,reception:4};
 for(const [role,n] of Object.entries(roles)){
  const asMe=async(sql,p)=>{await db.query("select set_config('test.me',$1,false)",[A(n)]);await db.exec('set role authenticated');try{return (await db.query(sql,p)).rows[0];}finally{await db.exec('reset role');}};
  const dom=new JSDOM('<body><button id="notif-bell-btn" hidden></button><div id="notif-panel" hidden></div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document;
  const calls=[],toasts=[],errors=[];let handler=null;w.addEventListener('error',e=>errors.push(e.message));
  w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};w.SSMPDAuth={currentAdmin:{id:A(n),name:role,role}};
  w.SSMPDDb={unsubscribe(){},client:{channel:()=>({on(ev,f,cb){if(f.table==='system_alert_notices'){assert.equal(f.filter,'recipient_admin_id=eq.'+A(n));handler=cb;}return this;},subscribe(){return this;}}),
   rpc:async(name,a)=>{calls.push([name,JSON.parse(JSON.stringify(a||{}))]);
    try{
     if(name==='personal_home_inbox')return {data:(await asMe('select public.personal_home_inbox() v')).v,error:null};
     if(name==='personal_home_read'){for(const k of a.p_keys)await asMe('insert into public.personal_notice_reads values(public.my_admin_id(),$1) on conflict do nothing returning 1',[k]);return {data:null,error:null};}
     if(name==='system_alert_notice')return {data:(await asMe('select public.system_alert_notice($1) v',[a.p_id])).v,error:null};
    }catch(e){return {data:null,error:{message:e.message}};}
    return {data:null,error:{message:'unexpected '+name}};}}};
  for(const f of ['personal-home','system-alert-notices'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
  const route=(type,id)=>{if(type==='sys_alert'){if(w.SSMPDSystemAlerts)w.SSMPDSystemAlerts.open(id);}};
  w.SSMPDPersonalHome.mountNotifications(w.SSMPDAuth.currentAdmin,{open:route});await wait(80);
  const bell=d.getElementById('notif-bell-btn'),panel=d.getElementById('notif-panel');
  bell.click();await wait(80);assert.equal(panel.hidden,false,role+': bell opens');
  const rows=[...panel.querySelectorAll('[data-home-notice^="sys:"]')],row=rows.find(r=>/واقع/.test(r.textContent))||null;
  if(role==='reception'){assert.equal(rows.length,0,'reception: no system alert');w.SSMPDSystemAlerts._stop();w.close();continue;}
  assert.ok(row,role+': alert in the bell');assert.match(row.textContent,/⚠️ تنبيه النظام: الربط مع ماسا واقع من 10 دقايق/);
  assert.equal(row.querySelector('.ph-ic').textContent,'⚠️');assert.ok(row.querySelector('.ph-dot'),'unread');
  row.click();await wait(150);
  assert.ok(calls.some(c=>c[0]==='personal_home_read'&&/^sys:/.test(c[1].p_keys[0])),'marked read');
  let win=d.querySelector('[data-sya]');assert.ok(win,role+': alert window');
  assert.equal(win.querySelector('#sya-title').textContent,'⚠️ الربط مع ماسا واقع');
  assert.equal(win.querySelector('[data-sya-msg]').textContent,'الربط مع ماسا واقع من 10 دقايق');
  assert.ok(win.querySelector('[data-sya-since]'),'since when');assert.match(win.querySelector('[data-sya-todo]').textContent,/سجّلوا أي حجز جديد يدوي/);
  assert.match(win.querySelector('[data-sya-at]').textContent,/[0-9]/);assert.doesNotMatch(win.textContent,/[٠-٩]/,'English digits');
  assert.equal(win.querySelector('[data-sya-x]').getAttribute('aria-label'),'قفل');
  win.querySelector('[data-sya-x]').click();await wait(20);assert.equal(d.querySelector('[data-sya]'),null,'✕ closes');
  const id=row.getAttribute('data-home-notice').slice(4);
  assert.ok((await asMe("select read_at from public.system_alert_notices where id=$1",[id])).read_at,'read on the server');
  await w.SSMPDSystemAlerts.open(id);d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait(20);assert.equal(d.querySelector('[data-sya]'),null,'Esc');
  await w.SSMPDSystemAlerts.open(id);d.querySelector('[data-sya-ok]').click();await wait(20);assert.equal(d.querySelector('[data-sya]'),null,'تمام');
  // someone else's alert → refused, no window
  const other=(await db.query('select id from public.system_alert_notices where recipient_admin_id<>$1 limit 1',[A(n)])).rows[0].id;
  await w.SSMPDSystemAlerts.open(other);assert.equal(d.querySelector('[data-sya]'),null);assert.ok(toasts.some(t=>/مش ليك/.test(t[0])),'refusal shown');
  // live: recovery arrives (first role triggers it; the others already have it)
  w.SSMPDSystemAlerts.wire();assert.equal(typeof handler,'function','realtime subscribed');
  if(role==='super_admin')assert.equal((await svc('bridge_up',null)).sent,3);
  const before=calls.filter(c=>c[0]==='personal_home_inbox').length;handler({new:{}});await wait(150);
  assert.ok(calls.filter(c=>c[0]==='personal_home_inbox').length>before,'bell refreshed');
  if(panel.hidden){bell.click();await wait(80);}
  const up=[...panel.querySelectorAll('[data-home-notice^="sys:"]')].find(r=>/رجع يشتغل/.test(r.textContent));assert.ok(up,'recovery in the bell');
  assert.equal(up.querySelector('.ph-ic').textContent,'✅');
  up.click();await wait(150);win=d.querySelector('[data-sya]');assert.equal(win.querySelector('#sya-title').textContent,'✅ الربط مع ماسا رجع');
  assert.equal(win.querySelector('[data-sya-since]'),null);win.querySelector('[data-sya-x]').click();
  assert.deepEqual(errors,[],role+' errors');w.SSMPDSystemAlerts._stop();w.close();
 }
 console.log('PASS system alert DOM: super_admin / financial_manager / accountant see ⚠️ «تنبيه النظام» in the real bell, open it (real RPC, marks read), ✕/Esc/تمام close, someone else\'s refused, live refresh, recovery ✅; reception sees nothing.');
})().catch(e=>{console.error(e);process.exit(1);});
