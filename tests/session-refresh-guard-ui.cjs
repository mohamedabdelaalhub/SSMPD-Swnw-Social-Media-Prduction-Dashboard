// «permission denied for function clinic_reception_command» on «تسجيل حضور المريض» (live 2026-12-08, Mazen / reception). Live dry-run: the
// same call AS the reception member is accepted; with NO session (anon key only) it is exactly that text — the page lost its login.
// Covers assets/js/db.js (one client + the session guard), assets/js/app.js (back to the same screen after «سجّل دخول») and the 10
// modules that had their own client. Playwright (real fetch / Response / Headers) with the REAL db.js; the server is mocked here:
// GoTrue token endpoint WITH refresh-token rotation (a used refresh token is refused, as live) + PostgREST answers by bearer
// (anon → 42501 «permission denied …», an expired access token → 401 PGRST301, the current one → ok). The supabase client is a small
// stand-in with the same contract the guard relies on (shared storage key, rotation → the loser is signed out, global.fetch for
// /rest/v1/). Steps:
//   R0 the cause (old pages): two clients on the same login refresh together → one is signed out → its save goes out as anon →
//      «permission denied for function clinic_reception_command»
//   R1 one client: the 10 modules take window.SSMPDDb.client (source guard: no second auto-refreshing client on the page)
//   R2 the access token expired → «حفظ» (receptionCommand 'arrive') is refreshed once and sent again: SAME body (same token), new
//      bearer, saved; no message
//   R3 the call went out as anon but the stored login is still good → refreshed, sent again, saved
//   R4 the login is really gone → «جلستك انتهت — سجّل دخولك تاني» (Arabic, never the English text), ✕ closes it; «سجّل دخول» keeps the
//      screen + member and signs out locally → the login page; after the login app.js opens the same screen (same member only)
//   R5 a real refusal with a good token (42501 for the member) → untouched: one call, no refresh, no message
//   R6 nobody logged in (the login page) → untouched
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const ROOT=path.resolve(__dirname,'..'),DB=fs.readFileSync(path.join(ROOT,'assets/js/db.js'),'utf8'),APP=fs.readFileSync(path.join(ROOT,'assets/js/app.js'),'utf8');
const MODULES=['assets/js/patients/patient360.js','assets/js/hr/employee-assistant.js','assets/js/management/administrative-assistant.js',
 'assets/js/management/administrative-assistant-center.js','assets/js/content/digital-team-server-chat.js','assets/js/content/digital-team-communications.js',
 'assets/js/content/digital-team.js','assets/js/content/sono-ai-assist.js','assets/js/content/digital-team-chat.js','assets/js/content/task-file-scan-summary.js'];
const SHOTS=process.env.RECEPTION_QA,ANON='anon-key-public';
// the stand-in supabase client: what db.js and the guard use
const FAKE=`(function(){
 var KEY='sb-db-auth-token';
 function read(){try{return JSON.parse(localStorage.getItem(KEY)||'null');}catch(e){return null;}}
 function createClient(url,key,opts){
  var f=(opts&&opts.global&&opts.global.fetch)||function(a,b){return fetch(a,b);};
  var session=read();window.__clients=(window.__clients||0)+1;
  var auth={
   getSession:function(){return Promise.resolve({data:{session:session},error:null});},
   refreshSession:function(){var s=session||read();if(!s)return Promise.resolve({data:{session:null},error:{message:'Auth session missing!'}});
    return f(url+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:s.refresh_token})})
     .then(function(r){return r.json().then(function(j){
      if(!r.ok){session=null;localStorage.removeItem(KEY);return {data:{session:null},error:{message:j.error_description||'refresh failed'}};}   // as GoTrue: the loser is signed out
      session=j;localStorage.setItem(KEY,JSON.stringify(j));return {data:{session:j},error:null};});});},
   signOut:function(o){window.__signedOut=(o&&o.scope)||'global';session=null;localStorage.removeItem(KEY);return Promise.resolve({error:null});},
   _drop:function(){session=null;}
  };
  function rpc(fn,args){var tok=session?session.access_token:key;
   return f(url+'/rest/v1/rpc/'+fn,{method:'POST',headers:{apikey:key,Authorization:'Bearer '+tok,'Content-Type':'application/json'},body:JSON.stringify(args||{})})
    .then(function(r){return r.json().then(function(j){return r.ok?{data:j,error:null}:{data:null,error:j};});});}
  return {auth:auth,rpc:rpc};
 }
 window.supabase={createClient:createClient};
})();`;
async function open(browser,{signedIn=true,width=1280}={}){
 const page=await browser.newPage({viewport:{width,height:width<500?844:800},deviceScaleFactor:SHOTS?2:1}),errors=[],calls=[],server={access:'acc-1',refresh:'ref-1',n:1,expired:new Set(['acc-0'])};
 page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://db.test/**',async r=>{const u=new URL(r.request().url()),h=r.request().headers(),body=r.request().postData()||'';
  if(u.pathname==='/auth/v1/token'){const rt=JSON.parse(body).refresh_token;
   if(rt!==server.refresh)return r.fulfill({status:400,contentType:'application/json',body:JSON.stringify({error:'invalid_grant',error_description:'Invalid Refresh Token: Already Used'})});
   server.expired.add(server.access);server.n++;server.access='acc-'+server.n;server.refresh='ref-'+server.n;
   return r.fulfill({contentType:'application/json',body:JSON.stringify({access_token:server.access,refresh_token:server.refresh,expires_in:3600,token_type:'bearer'})});}
  const bearer=String(h.authorization||'').replace(/^Bearer\s+/i,'');calls.push({fn:u.pathname.split('/').pop(),bearer,body});
  if(u.pathname==='/rest/v1/rpc/genuinely_refused')return r.fulfill({status:403,contentType:'application/json',body:JSON.stringify({code:'42501',message:'permission denied for function genuinely_refused'})});
  if(bearer===ANON)return r.fulfill({status:403,contentType:'application/json',body:JSON.stringify({code:'42501',message:'permission denied for function clinic_reception_command',details:null,hint:null})});
  if(server.expired.has(bearer))return r.fulfill({status:401,contentType:'application/json',body:JSON.stringify({code:'PGRST301',message:'JWT expired'})});
  if(bearer===server.access)return r.fulfill({contentType:'application/json',body:JSON.stringify({ok:true,token:JSON.parse(body).p_token})});
  return r.fulfill({status:401,contentType:'application/json',body:JSON.stringify({code:'PGRST301',message:'JWT expired'})});
 });
 await page.route('https://app.test/**',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="font-family:system-ui"><main><h1>تسجيل حضور المريض</h1></main></body></html>'}));
 await page.goto('https://app.test/');
 await page.evaluate(({signedIn})=>{localStorage.setItem('sb-db-auth-token',JSON.stringify({access_token:'acc-1',refresh_token:'ref-1'}));
  sessionStorage.setItem('ssmpd_active_tab','reception_services');
  window.SSMPD_CONFIG={supabase:{url:'https://db.test',anonKey:'${ANON}'}};
  window.SSMPDAuth={currentAdmin:signedIn?{id:'61000000-0000-4000-8000-000000000003',role:'reception'}:null};},{signedIn});
 await page.evaluate(`window.SSMPD_CONFIG.supabase.anonKey=${JSON.stringify(ANON)}`);
 await page.addScriptTag({content:FAKE});
 await page.addScriptTag({content:DB});
 return {page,errors,calls,server};
}
const save=(page,token)=>page.evaluate(t=>window.SSMPDDb.receptionCommand('71000000-0000-4000-8000-000000000001','arrive',{id:'a1',encounter_type:'session',quantity:1},t)
 .then(d=>({ok:true,d}),e=>({ok:false,msg:String(e&&e.message||e)})),token);
const dialog=page=>page.evaluate(()=>{const b=document.querySelector('[data-session-expired]');return b?b.innerText:null;});
(async()=>{
 // R1 source guard: every module that had its own auto-refreshing client now takes the page's one
 for(const f of MODULES){const s=fs.readFileSync(path.join(ROOT,f),'utf8');
  for(const m of s.matchAll(/supabase\.createClient\(/g)){const before=s.slice(Math.max(0,m.index-60),m.index);
   assert(/SSMPDDb\.client\)\|\|(w|window)\.$/.test(before),`${f}: its own createClient only when the page has no SSMPDDb.client`);}}
 assert(/global:\s*\{\s*fetch:\s*guardedFetch\s*\}/.test(DB),'db.js: the page client goes through the session guard');
 const browser=await chromium.launch({args:['--no-sandbox']});try{
 // R0 the cause, with two clients the old way (no guard): one refresh wins, the other is signed out → anon → the live text
 {const {page,calls}=await open(browser);
  const r=await page.evaluate(async()=>{const a=window.supabase.createClient('https://db.test','anon-key-public',{}),b=window.supabase.createClient('https://db.test','anon-key-public',{});
   const [x,y]=await Promise.all([a.auth.refreshSession(),b.auth.refreshSession()]);const lost=x.error?a:b;
   return {one_failed:!!(x.error)!==!!(y.error),save:await lost.rpc('clinic_reception_command',{p_action:'arrive'})};});
  assert(r.one_failed,'R0: two clients refreshing the same login → exactly one loses');
  assert.equal(r.save.error&&r.save.error.message,'permission denied for function clinic_reception_command','R0: the loser saves as anon → the live text');
  await page.close();}
 // R2 expired access token → refreshed once, the SAME request again, saved
 {const o=await open(browser);o.server.expired.add('acc-1');   // the page's token (acc-1) ran out
  const r=await save(o.page,'11111111-1111-4111-8111-111111111111');
  assert(r.ok,'R2: saved after the refresh: '+JSON.stringify(r));
  assert.equal(o.calls.length,2,'R2: sent twice (the expired one, then once again)');
  assert.equal(o.calls[0].body,o.calls[1].body,'R2: the SAME request (same body, same idempotency token)');
  assert.equal(JSON.parse(o.calls[1].body).p_token,'11111111-1111-4111-8111-111111111111');
  assert.equal(o.calls[0].bearer,'acc-1');assert.equal(o.calls[1].bearer,o.server.access,'R2: the second one carries the new token');
  assert.equal(await dialog(o.page),null,'R2: no message');
  assert.equal(o.server.n,2,'R2: one refresh');await o.page.close();}
 // R3 went out as anon (in-memory session gone) but the stored login is good → refreshed, sent again, saved
 {const o=await open(browser);await o.page.evaluate(()=>window.SSMPDDb.client.auth._drop());
  const r=await save(o.page,'22222222-2222-4222-8222-222222222222');
  assert(r.ok,'R3: saved: '+JSON.stringify(r));
  assert.deepEqual(o.calls.map(c=>c.bearer),[ANON,o.server.access],'R3: anon first, then the refreshed token');
  assert.equal(o.calls[0].body,o.calls[1].body,'R3: the same request');
  assert.equal(await dialog(o.page),null,'R3: no message');await o.page.close();}
 // R4 the login is really gone (another client used the refresh token) → the Arabic message, ✕, «سجّل دخول»
 for(const width of [1280,390]){const o=await open(browser,{width});
  await o.page.evaluate(()=>window.SSMPDDb.client.auth._drop());o.server.refresh='ref-used-elsewhere';
  const r=await save(o.page,'33333333-3333-4333-8333-333333333333');
  assert(!r.ok,'R4: not saved');assert.equal(r.msg,'جلستك انتهت — سجّل دخولك تاني','R4: the member reads Arabic, not «permission denied …»');
  assert.match(await dialog(o.page),/جلستك انتهت — سجّل دخولك تاني[\s\S]*سجّل دخول/,'R4: the message with «سجّل دخول»');
  assert(await o.page.isVisible('[data-session-close]'),'R4: ✕ is there');
  const box=await o.page.locator('[data-session-expired] > div').boundingBox();assert(box.x>=0&&box.x+box.width<=width,'R4: inside the screen '+width);
  if(SHOTS){fs.mkdirSync(SHOTS,{recursive:true});await o.page.screenshot({path:path.join(SHOTS,'session-expired-'+width+'.png')});}
  await o.page.click('[data-session-close]');assert.equal(await dialog(o.page),null,'R4: ✕ closes it');
  await save(o.page,'44444444-4444-4444-8444-444444444444');assert(await dialog(o.page),'R4: a second failed save shows it again');
  const nav=o.page.waitForNavigation({timeout:5000});await o.page.click('[data-session-login]');await nav;
  const after=await o.page.evaluate(()=>({rl:JSON.parse(sessionStorage.getItem('ssmpd_relogin')||'null'),login:localStorage.getItem('sb-db-auth-token')}));
  assert.deepEqual(after.rl,{tab:'reception_services',owner:'61000000-0000-4000-8000-000000000003'},'R4: «سجّل دخول» keeps the screen and the member');
  assert.equal(after.login,null,'R4: signed out locally → the login page');
  assert.equal(o.calls.filter(c=>c.bearer!==ANON).length,0,'R4: nothing was sent with a bad token');
  await o.page.close();}
 // R4b app.js after the login: the same screen for the same member only (the snippet app.js runs on a successful login)
 {const m=APP.match(/try\{var rl=JSON\.parse\(sessionStorage\.getItem\('ssmpd_relogin'\)[^\n]*\n/);assert(m,'app.js restores the screen after the login');
  const {JSDOM}=(()=>{try{return require('./helpers/page-jsdom.cjs');}catch(e){return {JSDOM:null};}})();
  const run=(rl)=>{const store={ssmpd_relogin:JSON.stringify(rl)};const sessionStorage={getItem:k=>k in store?store[k]:null,setItem:(k,v)=>{store[k]=String(v);},removeItem:k=>{delete store[k];}};
   new Function('sessionStorage','ACTIVE_TAB_KEY',m[0])(sessionStorage,'ssmpd_active_tab');return store;};
  const s=run({tab:'reception_services',owner:'A'});assert.equal(s.ssmpd_active_tab,'reception_services');assert.equal(s.ssmpd_active_tab_owner,'A');assert(!('ssmpd_relogin' in s),'used once');
  assert(APP.includes("if(sessionStorage.getItem('ssmpd_active_tab_owner')!==admin.id)savedTab=null;"),'boot opens it only for the same member');}
 // R5 a real refusal with a good token → untouched
 {const o=await open(browser);
  const r=await o.page.evaluate(()=>window.SSMPDDb.client.rpc('genuinely_refused',{}));
  assert.equal(r.error.message,'permission denied for function genuinely_refused','R5: the server\'s own answer');
  assert.equal(o.calls.length,1,'R5: one call, no refresh');assert.equal(o.server.n,1,'R5: no refresh');assert.equal(await dialog(o.page),null);await o.page.close();}
 // R6 nobody logged in → untouched
 {const o=await open(browser,{signedIn:false});await o.page.evaluate(()=>window.SSMPDDb.client.auth._drop());
  const r=await save(o.page,'55555555-5555-4555-8555-555555555555');
  assert(!r.ok&&/permission denied/.test(r.msg),'R6: the login page keeps the server answer');assert.equal(o.calls.length,1);assert.equal(o.server.n,1);assert.equal(await dialog(o.page),null);await o.page.close();}
 }finally{await browser.close();}
 console.log('PASS session guard (db.js + app.js + 10 modules): R0 two clients on one login → one signed out → «permission denied …» (the live cause); R1 one client on the page; R2 expired token → refreshed once, SAME request (same token) saved; R3 anon with a good stored login → refreshed, saved; R4 login gone → «جلستك انتهت — سجّل دخولك تاني» + ✕ + «سجّل دخول» (same screen, same member) 1280/390; R5 a real refusal untouched; R6 nobody logged in untouched.');
})().catch(e=>{console.error(e);process.exit(1);});
