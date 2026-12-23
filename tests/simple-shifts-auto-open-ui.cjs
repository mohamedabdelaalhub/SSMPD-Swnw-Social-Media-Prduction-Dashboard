// Simple shifts 3/8 (owner 2026-12-23): real Chromium at 390px, role reception, LIVE workspace, no open shift. The real «درجي» bar and card, the real «تسجيل تحصيل»
// window (reception-services.js) and the real shift-guard wrapper: cash → the shift opens, then «collect» goes with its id; wallet → no shift; no drawer → the reason
// stays in the window and nothing is sent. SHOTS=<dir> saves the screenshots. Invented data only.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const WS=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8').split('\n'),mi=WS.findIndex(l=>l.startsWith('function modal(title,body,save,onSaved,opts)')),MODAL=WS.slice(mi,mi+3).join('\n');
const data={workspace:{id:'ws1',mode:'live'},patients:[{id:'p5',name:'مريضة تجريبية',file_no:'P-2026-000777',phone:'01000000000'}],family_links:[],packages:[],invoices:[{id:'i1',patient_id:'p5',description:'كشف أسنان',amount:400,due:400,invoice_no:'INV-1'}],shifts:[],registers:[{id:'r1',name:'درج 1'}]};
(async()=>{const b=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});try{
 const ctx=await b.newContext({viewport:{width:390,height:844},deviceScaleFactor:process.env.SHOTS?2:1}),p=await ctx.newPage(),errors=[];p.on('pageerror',e=>errors.push(e.message));
 const shot=async n=>{if(process.env.SHOTS){await p.waitForTimeout(300);await p.screenshot({path:process.env.SHOTS+'/'+n+'-390.png'});}};
 const boot=async on=>{await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div style="padding:14px;display:grid;gap:14px"><div id="home"></div><div id="bar"></div></div></body></html>'}));await p.goto('https://reception.test/');
  for(const f of ['styles','reception-workspace','reception-drawer'])await p.addStyleTag({path:'assets/css/'+f+'.css'});
  await p.evaluate(([data,on])=>{window.sent=[];window.toasts=[];window.NODRAWER=false;window.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};window.SSMPDRoles={rolesOf:()=>['reception'],canSeeTab:()=>true,hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDToast={show:m=>toasts.push(m)};
   window.SSMPDDb={receptionSnapshot:()=>Promise.resolve(null),client:{rpc:(n,a)=>{sent.push([n,a]);if(n==='clinic_finance_hand_in')return Promise.resolve({data:{enabled:on,shift:null,mine:[],colleagues:[]}});if(n==='clinic_reception_shift_reminder')return Promise.resolve({data:{show:true,state:'need_open'}});
    if(n==='clinic_finance_shift_ensure')return Promise.resolve(NODRAWER?{data:null,error:{message:'مفيش درج متسجّل باسمك، والكاش والفيزا محتاجين درج. كلّم الحسابات يجهّزلك درج.'}}:{data:{enabled:true,shift_id:'s9',opened:true}});
    if(n==='clinic_reception_command')return Promise.resolve({data:{id:'pay1',receipt_no:'RC-1'}});return Promise.resolve({data:null});}}};window.__data=data;},[data,on]);
  await p.addScriptTag({content:'var esc=function(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});};var friendly=function(e){return e;};var host=null;var load=function(){};'+MODAL+';window.__modal=modal;'});
  for(const f of ['reception/reception-shift-guard','reception/reception-drawer','reception/reception-services'])await p.addScriptTag({path:'assets/js/'+f+'.js'});
  await p.waitForFunction(()=>SSMPDDb.client.__rsgWrapped);
  await p.evaluate(async()=>{const d=window.__data,E=esc;window.__ctx={host:document.body,workspace:'ws1',from:'d',to:'d',data:d,esc:E,money:v=>Number(v||0).toLocaleString('en-US')+' ج.م',lookup:(l,id,k)=>{const r=(d[l]||[]).find(x=>x.id===id);return r?r[k||'name']:'—';},btn:()=>'',
    field:(n,t,type,v,extra)=>'<label>'+E(t)+'<input name="'+n+'" type="'+(type||'text')+'" value="'+E(v==null?'':v)+'" '+(extra||'required')+'></label>',select:(n,t,rows,ch)=>'<label>'+E(t)+'<select name="'+n+'" required>'+rows.map(r=>'<option value="'+E(r[0])+'"'+(r[0]===ch?' selected':'')+'>'+E(r[1])+'</option>').join('')+'</select></label>',
    modal:window.__modal,command:(a,pl,k)=>SSMPDDb.client.rpc('clinic_reception_command',{p_workspace:'ws1',p_action:a,p_payload:pl,p_token:k}).then(r=>{if(r.error)throw new Error(r.error.message);return r.data;})};
    await SSMPDReceptionDrawer.mountHome(document.querySelector('#home'));await SSMPDReceptionDrawer.mountBar(document.querySelector('#bar'));});await p.waitForTimeout(100);};
 const openCollect=async()=>{await p.evaluate(()=>SSMPDReceptionModules.act('collect-invoice','i1',window.__ctx));await p.waitForSelector('.rx-modal [name="shift_id"]');await p.waitForTimeout(80);};
 const count=n=>p.evaluate(n=>sent.filter(x=>x[0]===n).length,n),pays=()=>p.evaluate(()=>sent.filter(x=>x[0]==='clinic_reception_command').map(x=>x[1]));
 const save=()=>p.locator('.rx-modal button[type="submit"]').click();
 // OFF: today's window
 await boot(false);assert.match(await p.textContent('#home'),/مفيش وردية مفتوحة ليك/);await openCollect();assert.equal(await p.locator('.rx-modal [data-rx-no-shift]').count(),1);assert.equal(await p.locator('.rx-modal option[value="auto"]').count(),0);
 // ON
 await boot(true);assert.match(await p.textContent('#home'),/هتتفتح لوحدها/);assert.equal(await p.locator('#home [data-rd="collect"]').count(),1);assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll');await shot('9-before-first-payment');
 await openCollect();assert.equal(await p.inputValue('.rx-modal [name="shift_id"]'),'auto');assert.equal(await p.locator('.rx-modal .modal-close').count(),1);await p.fill('.rx-modal [name="reference"]','CASH-1');await shot('10-collect');
 await save();await p.waitForSelector('.rx-modal',{state:'detached'});assert.equal(await count('clinic_finance_shift_ensure'),1);{const a=(await pays()).at(-1);assert.equal(a.p_action,'collect');assert.equal(a.p_payload.shift_id,'s9');assert.equal(a.p_payload.method,'cash');}
 assert.ok((await p.evaluate(()=>toasts)).includes('ورديتك اتفتحت لوحدها'));
 // no drawer: cash is refused with the reason in the window; the same person can still take a wallet payment
 await p.evaluate(()=>{NODRAWER=true;});const n=(await pays()).length;await openCollect();await p.fill('.rx-modal [name="reference"]','CASH-2');await save();await p.waitForFunction(()=>/كلّم الحسابات/.test(document.querySelector('.rx-modal').innerText));assert.equal((await pays()).length,n,'not sent');await shot('11-no-drawer');
 await p.locator('.rx-modal .modal-close').click();const e0=await count('clinic_finance_shift_ensure');await openCollect();await p.selectOption('.rx-modal [name="method"]','wallet');await p.fill('.rx-modal [name="reference"]','W-1');
 await save();await p.waitForSelector('.rx-modal',{state:'detached'});assert.equal((await pays()).at(-1).p_payload.shift_id,undefined);assert.equal(await count('clinic_finance_shift_ensure'),e0,'wallet opens no shift');
 assert.deepEqual(errors,[]);console.log('simple-shifts-auto-open-ui: ok');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
