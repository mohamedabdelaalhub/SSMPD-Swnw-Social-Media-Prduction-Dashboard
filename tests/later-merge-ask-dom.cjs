// ci:fast
// «الحجز التلقائي اللي بيفضل مفتوح» (owner 2026-12-05 «اسأل الموظف قبل ما يتقفل»): assets/js/reception/reception-later-merge.js on
// top of the REAL assets/js/reception/arrival-collect.js + assets/js/toast.js, as the RECEPTION role on the LIVE workspace.
//  - an arrival on the new booking → the window «الحجز التلقائي ده نفس الزيارة؟» lists ONLY the same patient's «الخدمة تتحدد عند الحضور»
//    booking that is «محجوز» with the same doctor the same day (not another patient's, not another doctor's, not a normal booking);
//  - «لأ سيبه» (the focused default) and ✕ and Esc send nothing;
//  - «أيوه نفس الزيارة — اقفله» → clinic_reception_command('cancel', {id, reason:'اتدمج مع زيارة الوصول'}) once, toast, reload;
//  - both hooks: today board (afterArrive) and الحجز والاستقبال (onCommand 'arrive');
//  - nothing to close → no window; the demo workspace → no read at all.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=30)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const dom=new JSDOM('<main></main>',{url:'https://rx.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document,errors=[],calls=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>true,canSeeTab:()=>true};
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
 let appts=[];
 const snap=()=>({appointments:appts,services:[{id:'s-later',code:'LATER-LAB',name:'الخدمة تتحدد عند الحضور',placeholder:true},{id:'s-cbc',code:'CBC',name:'CBC'}],
  providers:[{id:'lab',name:'المعمل'},{id:'derm',name:'د. جلدية'}],patients:[]});
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_reception_snapshot')return {data:snap(),error:null};
  if(n==='clinic_reception_command'&&a.p_action==='cancel')return {data:{ok:true},error:null};return {data:null,error:{message:'unexpected '+n}};}}};
 w.eval(fs.readFileSync('assets/js/toast.js','utf8'));
 w.eval(fs.readFileSync('assets/js/reception/arrival-collect.js','utf8'));
 w.eval(fs.readFileSync('assets/js/reception/reception-later-merge.js','utf8'));
 const AC=w.SSMPDArrivalCollect,LM=w.SSMPDLaterMerge;assert.ok(AC.__laterMerge,'hooked into arrival-collect');
 const toasts=[];const T=w.SSMPDToast.show;w.SSMPDToast.show=(m,k)=>{toasts.push([m,k]);try{return T.call(w.SSMPDToast,m,k);}catch(_){}};
 let loads=0;const c={workspace:'ws-live',data:{workspace:{mode:'live'},appointments:[]},load:()=>{loads++;},modal:()=>null};
 const at=(h,m)=>new Date(Date.parse(day+'T00:00:00+02:00')+(h*60+m)*60000).toISOString();
 appts=[
  {id:'new',status:'arrived',patient_id:'p1',provider_id:'lab',service_id:'s-cbc',starts_at:at(22,40),service_later:false},
  {id:'auto',status:'booked',patient_id:'p1',provider_id:'lab',service_id:'s-later',starts_at:at(22,25),service_later:true},
  {id:'other-pt',status:'booked',patient_id:'p2',provider_id:'lab',service_id:'s-later',starts_at:at(22,25),service_later:true},
  {id:'other-dr',status:'booked',patient_id:'p1',provider_id:'derm',service_id:'s-later',starts_at:at(21,0),service_later:true},
  {id:'normal',status:'booked',patient_id:'p1',provider_id:'lab',service_id:'s-cbc',starts_at:at(23,0),service_later:false},
  {id:'done',status:'cancelled',patient_id:'p1',provider_id:'lab',service_id:'s-later',starts_at:at(20,0),service_later:true}];
 const box=()=>d.querySelector('[data-later-merge]'),cancels=()=>calls.filter(x=>x[0]==='clinic_reception_command');
 const until=async(f,n=100)=>{for(let i=0;i<n&&!f();i++)await wait(20);return f();};
 // 1) today board «وصل» → afterArrive → the window; ✕ sends nothing
 AC.afterArrive({c,workspace:'ws-live',appointment_id:'new'});
 assert.ok(await until(box),'the window opens after the arrival');
 assert.equal(d.querySelector('#lm-title').textContent,'الحجز التلقائي ده نفس الزيارة؟');
 const msg=d.querySelector('[data-lm-msg]').textContent;
 assert.match(msg,/لسه عليه حجز تلقائي النهارده الساعة 10:25 م مع المعمل مكتوب عليه «الخدمة تتحدد عند الحضور» وحالته «محجوز»/);
 assert.match(msg,/«اتدمج مع زيارة الوصول»/);assert.doesNotMatch(msg,/[٠-٩]/,'English digits');
 assert.equal(d.activeElement&&d.activeElement.textContent,'لأ سيبه','the default is «لأ سيبه»');
 box().querySelector('[data-lm-x]').click();await wait();assert.equal(box(),null,'✕ closes (rule 10)');assert.equal(cancels().length,0,'✕ sends nothing');
 // 2) «لأ سيبه» sends nothing (الحجز والاستقبال path: onCommand 'arrive')
 for(const k in LM._asked)delete LM._asked[k];
 AC.onCommand('arrive',{id:'new'},c);assert.ok(await until(box),'onCommand arrive asks too');
 box().querySelector('[data-lm-keep]').click();await wait();assert.equal(box(),null);assert.equal(cancels().length,0,'«لأ سيبه» sends nothing');
 // Esc
 for(const k in LM._asked)delete LM._asked[k];
 AC.afterArrive({c,workspace:'ws-live',appointment_id:'new'});assert.ok(await until(box));
 d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait();assert.equal(box(),null,'Esc closes');assert.equal(cancels().length,0);
 // the same arrival is not asked twice in a row
 AC.afterArrive({c,workspace:'ws-live',appointment_id:'new'});await wait(200);assert.equal(box(),null,'asked once per arrival');
 // 3) «أيوه نفس الزيارة — اقفله» → the usual cancel, only the auto-booking
 for(const k in LM._asked)delete LM._asked[k];
 AC.afterArrive({c,workspace:'ws-live',appointment_id:'new'});assert.ok(await until(box));
 box().querySelector('[data-lm-yes]').click();
 assert.ok(await until(()=>cancels().length===1&&toasts.length),'cancel sent');
 const [,args]=cancels()[0];
 assert.equal(args.p_workspace,'ws-live');assert.equal(args.p_action,'cancel');assert.equal(JSON.stringify(args.p_payload),JSON.stringify({id:'auto',reason:'اتدمج مع زيارة الوصول'}));assert.ok(args.p_token);
 await wait(50);assert.deepEqual([...toasts.at(-1)],['اتقفل الحجز التلقائي — اتدمج مع زيارة الوصول','success']);assert.equal(loads,1,'the screen reloads');
 // 4) nothing left to close → no window
 appts=appts.map(x=>x.id==='auto'?{...x,status:'cancelled'}:x);for(const k in LM._asked)delete LM._asked[k];
 const r4=await LM.after({c,workspace:'ws-live',appointment_id:'new'});assert.equal(r4,'none');assert.equal(box(),null);
 // 5) demo workspace → no read
 const before=calls.length;for(const k in LM._asked)delete LM._asked[k];
 assert.equal(await LM.after({c:{workspace:'ws-demo',data:{workspace:{mode:'demo'}}},appointment_id:'new'}),'none');assert.equal(calls.filter((x,i)=>i>=before&&x[0]==='clinic_reception_snapshot').length,0,'demo: nothing read');
 assert.equal(cancels().length,1,'exactly one cancel in the whole run');
 assert.deepEqual(errors,[]);
 console.log('PASS later-merge ask (reception, live): after «وصل» / «تسجيل حضور» the window lists only the same patient\'s same-doctor same-day «الخدمة تتحدد عند الحضور» booking; ✕ / «لأ سيبه» / Esc send nothing; «أيوه» cancels it once with «اتدمج مع زيارة الوصول»; nothing left / demo → no window.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
