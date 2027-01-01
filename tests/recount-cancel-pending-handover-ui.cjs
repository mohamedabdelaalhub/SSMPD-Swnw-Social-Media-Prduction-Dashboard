// ci:fast
// Staff request 2026-12-21: a cashier ended his shift with a peer handover to a colleague whose account was then deactivated. The handover stays «pending»,
// the card «تسليم ورديتك محتاج إعادة جرد» → «عِد الجرد وسلّم تاني» called reopen_end, the server refused, and the screen said only «حصلت مشكلة».
// Now (real browser, every SSMPDFinanceControls layer in index.html order + peer-handover.js, outermost act('treasury-recount')):
// a pending peer handover from the ended shift is offered as «إلغاء التسليم لـ <name>: <amount>» → «متأكد — إلغاء التسليم» → rpc 'cancel' (sender only) → the
// existing «إعادة الجرد» window → reopen_end; no pending handover → straight to the old window; ✕/«رجوع» cancel nothing; a non-Arabic server refusal is shown.
// Rule 9: reception cashier → clinic_finance_peer_handover('cancel'), clinic_finance_treasury_command('reopen_end'). Sample data only.
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
const idx=fs.readFileSync('index.html','utf8'),srcs=[...idx.matchAll(/<script src="(assets\/js\/[^"?]+)/g)].map(m=>m[1]);
const layers=srcs.filter(s=>fs.existsSync(s)&&/SSMPDFinanceControls\s*=/.test(fs.readFileSync(s,'utf8')));
(async()=>{
  const b=await chromium.launch({executablePath:fs.existsSync('/opt/pw-browsers/chromium')?'/opt/pw-browsers/chromium':undefined,args:['--no-sandbox']});
  const p=await b.newPage({viewport:{width:390,height:800}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><style>'+fs.readFileSync('assets/css/styles.css','utf8')+'</style></head><body></body></html>');
  await p.evaluate(()=>{
    window.__calls=[];window.__out=[];window.__reopenErr=null;
    window.SSMPDMoney={format:(v,o)=>Number(v).toLocaleString('en-US')+' '+(o&&o.unit||'')};window.SSMPDToast={show:t=>window.__calls.push(['toast',t])};
    window.SSMPDDb={financeTreasuryCommand:async(a,pl)=>{window.__calls.push([a,pl]);if(window.__reopenErr)throw new Error(window.__reopenErr);return{ok:true};},
      client:{rpc:async(fn,a)=>{if(fn==='clinic_finance_peer_handover'){window.__calls.push(['peer.'+a.p_action,a.p_payload]);if(a.p_action==='inbox')return{data:{incoming:[],outgoing:window.__out}};if(a.p_action==='cancel'){window.__out=[];return{data:{ok:true}};}}return{data:null};}}};
  });
  for(const s of layers)await p.addScriptTag({content:fs.readFileSync(s,'utf8')+'\n//# sourceURL='+s});
  await p.addScriptTag({content:fs.readFileSync('assets/js/reception/peer-handover.js','utf8')});
  await p.evaluate(()=>{const esc=v=>String(v==null?'':v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    window.__h={esc,money:n=>(Number(n)||0).toFixed(2),
      modal:(title,body,save)=>{const r=document.createElement('div');r.className='fc-modal';r.innerHTML='<section><h3>'+esc(title)+'</h3><button type="button" data-fc-x>✕</button><form>'+body+'<p data-fc-status></p><button type="submit">حفظ</button></form></section>';document.body.appendChild(r);
        r.querySelector('[data-fc-x]').onclick=()=>r.remove();r.querySelector('form').onsubmit=async e=>{e.preventDefault();try{await save({}, 'k1');r.remove();}catch(er){r.querySelector('[data-fc-status]').textContent=er.message;}};}};});
  const reset=async out=>p.evaluate(o=>{document.querySelectorAll('.peer-handover,.fc-modal').forEach(e=>e.remove());window.__calls=[];window.__out=o;window.__reopenErr=null;},out);
  const press=()=>p.evaluate(()=>window.SSMPDFinanceControls.act('treasury-recount','s1',{me:'u1'},window.__h));
  const calls=()=>p.evaluate(()=>window.__calls.map(c=>c[0]));
  const PEND=[{id:'h1',to_name:'زميل تجريبي',amount:0,from_shift_id:'s1'}];
  // 1) pending peer handover → offered, two-step confirm, cancel sent, then the old window and reopen_end
  await reset(PEND);assert.equal(await press(),true);await p.waitForSelector('[data-peer-cancel-first]');
  assert.equal(await p.$('.fc-modal'),null,'the recount window waits for the cancel');
  assert.match(await p.$eval('[data-peer-cf-cancel]',e=>e.textContent),/^إلغاء التسليم لـ زميل تجريبي: 0 $|^إلغاء التسليم لـ زميل تجريبي: 0/);
  await p.click('[data-peer-cf-cancel]');assert.equal((await calls()).includes('peer.cancel'),false,'one click does not cancel');
  await p.click('[data-peer-cf-yes]');await p.waitForSelector('.fc-modal h3');
  assert.deepEqual((await calls()).filter(c=>c.startsWith('peer.')),['peer.inbox','peer.cancel']);assert.equal(await p.$eval('.fc-modal h3',e=>e.textContent),'إعادة الجرد');assert.equal(await p.$('[data-peer-cancel-first]'),null);
  await p.click('.fc-modal button[type=submit]');await p.waitForFunction(()=>window.__calls.some(c=>c[0]==='reopen_end'));
  assert.deepEqual(await p.evaluate(()=>window.__calls.find(c=>c[0]==='reopen_end')[1]),{shift_id:'s1'});
  // 2) no pending handover → straight to the old window, nothing cancelled
  await reset([]);await press();await p.waitForSelector('.fc-modal h3');assert.equal((await calls()).includes('peer.cancel'),false);
  // 3) a non-Arabic server refusal is shown with its reason, not swallowed
  await p.evaluate(()=>{window.__reopenErr='pending peer handover exists';});await p.click('.fc-modal button[type=submit]');await p.waitForFunction(()=>/تعذّر إعادة الجرد: pending peer handover exists/.test(document.querySelector('[data-fc-status]').textContent));
  // 4) ✕ and «رجوع» close the cancel window without cancelling (rule 10)
  await reset(PEND);await press();await p.waitForSelector('[data-peer-cancel-first]');await p.click('[data-peer-cancel-first] [data-peer-x]');assert.equal(await p.$('[data-peer-cancel-first]'),null);
  await press();await p.waitForSelector('[data-peer-cancel-first]');await p.click('[data-peer-cancel-first] [data-peer-close]');assert.equal(await p.$('[data-peer-cancel-first]'),null);
  assert.equal((await calls()).includes('peer.cancel'),false,'closing cancels nothing');
  // 5) a pending handover that belongs to ANOTHER shift of his is not offered for this one
  await reset([{id:'h9',to_name:'آخر',amount:5,from_shift_id:'s2'}]);await press();await p.waitForSelector('.fc-modal h3');assert.equal(await p.$('[data-peer-cancel-first]'),null);
  assert.deepEqual(errs,[]);console.log('PASS recount: pending peer handover from the ended shift is cancellable first (two-step), then reopen_end; server reason shown; ✕/رجوع cancel nothing');await b.close();process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
