// ci:fast
// Simple shifts 3/8 (owner 2026-12-23): the first cash/card payment opens the shift. Real reception-shift-guard.js wrapper + real paintShifts()/splitReceipt()
// + real reception-drawer.js + reception-shift-reminder.js in jsdom. The server contract is proven by tests/simple-shifts-auto-open-sql.cjs.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const read=f=>fs.readFileSync('assets/js/reception/'+f,'utf8'),svc=read('reception-services.js'),tick=(n=30)=>new Promise(r=>setTimeout(r,n));
const form0=svc.slice(svc.indexOf('function shiftLabel('),svc.indexOf('function rows(c,list,key){')),split=svc.slice(svc.indexOf('function splitReceipt('),svc.indexOf('function splitReceipt(')+2600);
async function boot(on,o={}){
 const dom=new JSDOM('<!doctype html><body><nav><button data-goto="reception_services"></button></nav><div id="home"></div><div id="bar"></div><form><label>وردية<select name="shift_id"></select></label></form></body>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,sent=[],toasts=[];
 const S={ensure:o.ensure||(()=>({data:{enabled:true,shift_id:'s9',opened:true}})),pay:()=>({data:{ok:1}}),reminder:{show:true,state:'need_open',reason:'punched',first_in:new Date().toISOString()}};
 w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={rolesOf:a=>[a.role],canSeeTab:()=>true,hasAnyRole:(a,r)=>r.includes(a.role)};w.SSMPDToast={show:(m,k)=>toasts.push(m)};
 if(!w.crypto||!w.crypto.randomUUID)Object.defineProperty(w,'crypto',{value:{randomUUID:()=>require('crypto').randomUUID()}});
 w.SSMPDDb={receptionSnapshot:()=>Promise.resolve(null),client:{rpc:(n,a)=>{sent.push([n,a]);
  if(n==='clinic_finance_hand_in')return Promise.resolve({data:{enabled:on,shift:null,mine:[],colleagues:[]}});
  if(n==='clinic_finance_shift_ensure')return Promise.resolve().then(S.ensure);
  if(n==='clinic_reception_shift_guard')return Promise.resolve({data:{locked:false}});
  if(n==='clinic_reception_shift_reminder')return Promise.resolve({data:S.reminder});
  if(n==='clinic_reception_command')return Promise.resolve(S.pay(a));
  return Promise.resolve({data:null});}}};
 w.eval(read('reception-shift-guard.js'));w.eval(read('reception-drawer.js'));w.eval(read('reception-shift-reminder.js'));
 for(let i=0;i<20&&!w.SSMPDDb.client.__rsgWrapped;i++)await tick();
 w.eval('var acted=[];function act(a){acted.push(a);}'+form0+';window.paint=paintShifts;window.fresh=freshShifts;');
 const c={workspace:'ws',esc:String,lookup:(l,id)=>id,data:{workspace:{mode:o.mode||'live'},registers:[],shifts:o.shifts||[]}};
 return {w,d:w.document,S,c,sent,toasts,form:w.document.querySelector('form'),rpc:(a,p,t='tok')=>w.SSMPDDb.client.rpc('clinic_reception_command',{p_workspace:'ws',p_action:a,p_payload:p,p_token:t}),
  ensures:()=>sent.filter(x=>x[0]==='clinic_finance_shift_ensure').length,pays:()=>sent.filter(x=>x[0]==='clinic_reception_command')};
}
const vals=f=>[...f.elements.shift_id.options].map(o=>o.value);
(async()=>{
 // OFF: today's window, card and popup; the payment goes through untouched
 {const t=await boot(false);t.w.fresh(t.c,t.form,null);await tick();assert.deepEqual(vals(t.form),['']);assert.ok(t.form.querySelector('[data-rx-no-shift] [data-rx-open-shift]'));
  const p={method:'cash',shift_id:'s1',amount:5};await t.rpc('collect',p);assert.equal(t.pays().at(-1)[1].p_payload,p,'same payload object');assert.equal(t.ensures(),0);
  await t.w.SSMPDReceptionDrawer.mountHome(t.d.querySelector('#home'));assert.match(t.d.querySelector('#home').textContent,/مفيش وردية مفتوحة ليك/);assert.equal(t.d.querySelector('[data-rd-auto]'),null);
  t.w.SSMPDShiftReminder.refresh();await tick();assert.ok(t.d.querySelector('[data-shift-reminder]'),'the popup still asks');}
 // ON: the window says the shift will open by itself; the payment opens it first, then goes with the real id
 const t=await boot(true);await t.w.SSMPDReceptionDrawer.mountHome(t.d.querySelector('#home'));await t.w.SSMPDReceptionDrawer.mountBar(t.d.querySelector('#bar'));await tick();
 assert.match(t.d.querySelector('#home [data-rd-auto]').textContent,/هتتفتح لوحدها/);assert.ok(t.d.querySelector('#home [data-rd="open_shift"]'),'the manual button stays');assert.deepEqual([...t.d.querySelectorAll('#home .rd-t')].map(b=>b.dataset.rd),['collect'],'«حصّل» is reachable before any shift');assert.ok(t.d.querySelector('#bar [data-rd="collect"]'));assert.ok(t.d.querySelector('#bar [data-rd="open_shift"]'));
 t.w.SSMPDShiftReminder.refresh();await tick();assert.equal(t.d.querySelector('[data-shift-reminder]'),null,'no popup');assert.ok(t.d.querySelector('[data-shift-fab]'),'the floating button stays');
 t.w.fresh(t.c,t.form,null);await tick();assert.deepEqual(vals(t.form),['','auto']);assert.equal(t.form.elements.shift_id.value,'auto');assert.equal(t.form.querySelector('[data-rx-no-shift]'),null);
 let r=await t.rpc('collect',{method:'cash',shift_id:'auto',amount:100},'k1');assert.equal(r.data.ok,1);
 {const i=t.sent.findIndex(x=>x[0]==='clinic_finance_shift_ensure'),j=t.sent.findIndex(x=>x[0]==='clinic_reception_command');assert.ok(i>=0&&i<j,'opened before the payment');
  const a=t.pays().at(-1)[1];assert.deepEqual({...a.p_payload},{method:'cash',shift_id:'s9',amount:100});assert.equal(a.p_token,'k1','the payment keeps its own token');assert.ok(t.toasts.includes('ورديتك اتفتحت لوحدها'));}
 // two payments at the same moment ask once
 {const n=t.ensures();await Promise.all([t.rpc('collect',{method:'cash',shift_id:'auto'}),t.rpc('collect_multi',{method:'pos',shift_id:'auto'})]);assert.equal(t.ensures(),n+1);assert.ok(t.pays().slice(-2).every(x=>x[1].p_payload.shift_id==='s9'));}
 // split receipt: only the cash part gets the shift
 await t.rpc('collect_split',{parts:[{method:'cash',shift_id:'auto'},{method:'bank',shift_id:null}]});assert.deepEqual([...t.pays().at(-1)[1].p_payload.parts].map(x=>x.shift_id),['s9',null]);
 // wallet / bank: no shift asked for, even for someone without a drawer
 {t.S.ensure=()=>({data:null,error:{message:'مفيش درج متسجّل باسمك'}});const n=t.ensures();r=await t.rpc('collect',{method:'wallet',amount:5});assert.equal(r.data.ok,1);assert.equal(t.ensures(),n);await t.rpc('collect',{method:'wallet',shift_id:'auto',amount:5});assert.equal(t.ensures(),n);assert.equal('shift_id' in t.pays().at(-1)[1].p_payload,false,'«auto» never reaches the server');
 // no drawer, a lost connection, or the switch just turned off: the payment is NOT sent and the reason shows
  const p=t.pays().length;r=await t.rpc('collect',{method:'cash',shift_id:'auto'});assert.match(r.error.message,/مفيش درج/);
  t.S.ensure=()=>{throw new Error('net');};await assert.rejects(()=>t.rpc('collect',{method:'cash',shift_id:'auto'}),/net/);
  t.S.ensure=()=>({data:{enabled:false}});r=await t.rpc('collect',{method:'cash',shift_id:'auto'});assert.match(r.error.message,/افتح ورديتك الأول/);assert.equal(t.pays().length,p,'nothing sent');}
 // a refused payment, then the retry: asks again and pays
 t.S.ensure=()=>({data:{enabled:true,shift_id:'s9',opened:false}});t.S.pay=()=>({data:null,error:{message:'اتدفعت قبل كده'}});r=await t.rpc('collect',{method:'cash',shift_id:'auto'},'k2');assert.ok(r.error);t.S.pay=()=>({data:{ok:2}});r=await t.rpc('collect',{method:'cash',shift_id:'auto'},'k2');assert.equal(r.data.ok,2);
 // an open shift is still picked as today; the trial workspace never gets "auto"
 t.c.data.shifts=[{id:'s3',register_id:'r',cashier_id:'me',status:'open'}];t.form.elements.shift_id.innerHTML='';t.w.paint(t.c,t.form,null);assert.deepEqual(vals(t.form),['','s3']);assert.equal(t.form.elements.shift_id.value,'s3');
 // my shift left open from another work day is not offered: «auto» lets the server close it and open today's. A colleague's stays; OFF keeps it as today
 {const old=new Date(Date.now()-30*36e5).toISOString(),list=[{id:'s3',register_id:'r',cashier_id:'me',status:'open',opened_at:old},{id:'s4',register_id:'r2',cashier_id:'you',status:'open',opened_at:old}];
  t.c.data.shifts=list;t.form.elements.shift_id.innerHTML='';t.w.paint(t.c,t.form,null);assert.deepEqual(vals(t.form),['','auto','s4']);assert.equal(t.form.elements.shift_id.value,'auto');
  const f=await boot(false,{shifts:list});f.w.paint(f.c,f.form,null);assert.equal(f.form.elements.shift_id.value,'s3');}
 t.c.data={workspace:{mode:'trial'},registers:[],shifts:[]};t.form.elements.shift_id.innerHTML='';t.w.paint(t.c,t.form,null);assert.deepEqual(vals(t.form),['']);
 assert.match(split,/autoShift\(c\.data\.workspace\)&&\/\^\(cash\|pos\)\$\/\.test\(v\['method_'\+n\]\)\?'auto':null/,'the split window uses the same rule');
 console.log('PASS simple shifts auto-open screens: OFF unchanged; opens before the payment; one opening for two payments; wallet untouched; failures send nothing; retry pays');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
