// ci:fast
// Slow server on «خدمات العيادات الخارجية» / «تشغيل اليوم» (2026-12-23 «canceling statement due to statement timeout»), reception on the live workspace:
//   first opening fails → plain Arabic + a retry button that works, never the English text; a refresh fails → the last data stays, with its time and
//   a retry; the note survives a redraw and leaves after a good refresh; nothing retries by itself; another week's data is never shown as this one;
//   a timed-out command says «ما اتسجلتش»; a dropped line on a command is not called unsaved; setup errors keep their own message and buttons.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const TO={message:'canceling statement due to statement timeout',code:'57014'},sleep=ms=>new Promise(r=>setTimeout(r,ms)),src=f=>fs.readFileSync('assets/js/'+f+'.js','utf8');
const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const snap={workspace:{id:'w',mode:'live'},can_manage:false,patients:[{id:'pt',file_no:'1',name:'مريض تجربة'}],services:[],providers:[],availability:[],appointments:[],visits:[],orders:[],packages:[],catalog_unavailable:[],consultation_scopes:{},provider_service_scopes:{}};
const board={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[{id:'1',patient_id:'p1',patient_name:'حالة تجربة',file_no:'F1',provider_id:'d1',provider_name:'طبيب',department:'عيادة',service_name:'كشف',starts_at:new Date().toISOString(),queue_status:'expected',priority:0,wait_minutes:0,due_invoices:[]}]};
(async()=>{
 const dom=new JSDOM('<main id="root"></main>',{url:'https://r.test/',runScripts:'outside-only'}),w=dom.window,errs=[];w.addEventListener('error',e=>errs.push(e.message));w.addEventListener('unhandledrejection',e=>errs.push(String(e.reason)));Object.defineProperty(w,'crypto',{value:webcrypto});
 w.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};w.SSMPDRoles={canSeeTab:(a,t)=>t!=='accounting'};w.SSMPDLegacyPackage={approvals:()=>{}};
 let mode='timeout',calls=0;w.SSMPDDb={receptionWorkspaces:async()=>[{id:'w',mode:'live'}],receptionBootstrap:async()=>'w',receptionSnapshot:async()=>{calls++;if(mode==='timeout')throw TO;if(mode==='offline')throw new Error('Failed to fetch');if(mode==='setup')throw new Error('صنف المستلزم غير متاح');return JSON.parse(JSON.stringify(snap));},receptionCommand:async()=>{throw mode==='offline'?new Error('Failed to fetch'):TO;},client:{rpc:async()=>({data:null})}};
 w.eval(src('reception/reception-workspace'));const q=s=>w.document.querySelector(s),root=q('#root');
 // first opening
 w.SSMPDReception.render(root);await sleep(60);assert.match(root.textContent,/السيستم بطيء دلوقتي/);assert(!/canceling|timeout/i.test(root.textContent),'no English');assert(q('[data-rx-busy-retry]'));assert.equal(calls,1);
 await sleep(300);assert.equal(calls,1,'nothing retries by itself');
 q('[data-rx-busy-retry]').click();await sleep(60);assert.equal(calls,2,'the button works');assert(q('[data-rx-busy-retry]')&&!q('[data-rx-busy-retry]').disabled);
 mode='ok';q('[data-rx-busy-retry]').click();await sleep(60);assert(q('.rx-shell'),'loaded');const g=q('[data-guide-skip]');if(g)g.click();assert(!q('[data-rx-stale]'));
 // a refresh fails: the data stays
 for(const bad of ['timeout','offline']){mode=bad;const n=calls;await w.SSMPDReception.ctx().load();assert.equal(calls,n+1);assert(q('.rx-shell'),'the screen stays');assert.equal(w.document.querySelectorAll('[data-rx-stale]').length,1);
  assert.match(q('[data-rx-stale]').textContent,/المعروض بيانات الساعة \d{1,2}:\d{2} (ص|م)/);assert(!/canceling|fetch/i.test(root.textContent));}
 q('[data-rx-section="patients"]').click();await sleep(20);assert(q('[data-rx-stale]'),'the note survives a redraw');assert(root.textContent.includes('مريض تجربة'),'the old data is still usable');
 await sleep(200);const n1=calls;mode='ok';q('[data-rx-stale-retry]').click();assert(q('[data-rx-stale-retry]').disabled,'no double press');await sleep(60);assert.equal(calls,n1+1);assert(!q('[data-rx-stale]'),'gone after a good refresh');
 // leaving and coming back while the server is slow: the last data again, with the note
 mode='timeout';w.SSMPDReception.render(root);await sleep(60);assert(q('.rx-shell')&&q('[data-rx-stale]'));mode='ok';q('[data-rx-stale-retry]').click();await sleep(60);
 // another period: never the old period's data
 mode='timeout';const f=q('.rx-period');if(f){f.elements.from.value='2026-01-01';f.elements.to.value='2026-01-01';f.dispatchEvent(new w.Event('submit',{cancelable:true}));await sleep(60);assert(!q('.rx-shell')&&q('[data-rx-busy-retry]'),'another period: message, not old data');mode='ok';q('[data-rx-busy-retry]').click();await sleep(60);assert(q('.rx-shell'));}else assert.fail('period form');
 // commands
 mode='timeout';await assert.rejects(()=>w.SSMPDReception.ctx().command('book',{},'t'),/العملية ما اتسجلتش/);mode='offline';await assert.rejects(()=>w.SSMPDReception.ctx().command('book',{},'t'),/Failed to fetch/);
 // a setup error keeps its message; its retry works on a first opening too
 mode='setup';w.SSMPDAuth.currentAdmin={id:'rec2',role:'reception'};w.SSMPDReception.render(root);await sleep(60);assert.match(root.textContent,/صنف المستلزم غير متاح/);const n2=calls;q('[data-rx-action="reload"]').click();await sleep(60);assert.equal(calls,n2+1,'the old retry button works on a first opening');
 assert(!root.textContent.includes('مريض تجربة'),'another person never sees the previous data');
 // ---- «تشغيل اليوم» ----
 let jm='timeout',jc=0;w.SSMPDDb.client.rpc=async n=>{if(n!=='clinic_reception_journey_hub_snapshot')return {data:null,error:{message:'x'}};jc++;return jm==='ok'?{data:JSON.parse(JSON.stringify(board)),error:null}:{data:null,error:TO};};
 w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false,canSeeTab:()=>true};w.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
 w.eval(src('today/today-operations'));const h=w.document.createElement('div');w.document.body.appendChild(h);const ctx={host:h,workspace:'w',data:{invoices:[]},modal:()=>null,field:()=>'',select:()=>''};h.innerHTML=w.SSMPDReceptionModules.panel('journey',ctx);await sleep(80);
 assert.match(h.textContent,/السيستم بطيء دلوقتي/);assert(!/canceling/i.test(h.textContent));jm='ok';h.querySelector('[data-journey-action="refresh"]').click();await sleep(80);assert(h.textContent.includes('حالة تجربة'));
 jm='timeout';h.querySelector('[data-journey-action="refresh"]').click();await sleep(80);assert(h.textContent.includes('حالة تجربة'),'the board stays');assert.equal(h.querySelectorAll('[data-rx-stale]').length,1);
 h.querySelector('[data-journey-filter]').click();await sleep(20);assert(h.querySelector('[data-rx-stale]'),'note survives a filter');const c0=jc;jm='ok';h.querySelector('[data-rx-stale-retry]').click();await sleep(80);assert.equal(jc,c0+1);assert(!h.querySelector('[data-rx-stale]'));
 jm='timeout';const di=h.querySelector('[data-journey-day]');di.value='2026-01-05';di.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(80);assert(!h.textContent.includes('حالة تجربة'),'another day: never the old board');assert.match(h.textContent,/السيستم بطيء دلوقتي/);
 assert(!/[٠-٩]/.test(root.textContent+h.textContent));assert.deepEqual(errs,[]);
 console.log('PASS reception keeps the last data on a slow server: Arabic message, working retry, no automatic retry, note until a good refresh, never another period / day / person.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
