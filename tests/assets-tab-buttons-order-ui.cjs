// ci:fast
// Live bug 2026-12-19 (reported by the FM): «الحسابات ← الأصول والإهلاك» showed only «تسجيل طلب» — «مصروف أو أصل ثابت»,
// «معدلات الإهلاك» and «تصنيفات مستنية الاعتماد» (#1537) never showed, because index.html loads finance-supplier-invoices.js (which
// adds them) BEFORE finance-business.js, whose «الأصول» panel replaced the whole tab. A REAL browser loads EVERY script that wraps
// SSMPDFinanceControls in the exact index.html order, renders the outermost «الأصول» panel as the accountant and as the financial
// manager, checks the three buttons are visible next to «تسجيل طلب» (nothing removed), and presses each through the outermost act():
// each opens its screen (lazy-loaded). The FM reaches «تصنيفات مستنية الاعتماد» and sees «اعتمد» on someone else's request; the
// accountant who made it does not. Also: the old form's «سجّله آجل على المورد» (#1633) still reaches «مصروف أو أصل ثابت» in this order.
// The RPC is stubbed here (its real body is pressed in tests/asset-or-expense-dom.cjs and tests/asset-credit-pointer-dom.cjs).
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
const idx=fs.readFileSync('index.html','utf8'),srcs=[...idx.matchAll(/<script src="(assets\/js\/[^"?]+)/g)].map(m=>m[1]);
const layers=srcs.filter(s=>fs.existsSync(s)&&/SSMPDFinanceControls\s*=/.test(fs.readFileSync(s,'utf8')));
const pos=f=>layers.indexOf('assets/js/finance/'+f+'.js');
assert.ok(pos('finance-supplier-invoices')>=0&&pos('finance-business')>pos('finance-supplier-invoices'),'the order that caused the bug is the one tested');
(async()=>{
  const b=await chromium.launch();const p=await b.newPage({viewport:{width:1280,height:900}});
  const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><style>'+fs.readFileSync('assets/css/finance-cash.css','utf8')+'</style></head><body><main id="host"></main></body></html>');
  await p.evaluate(()=>{
    window.__me='acc';
    const item={id:'c1',name:'جهاز تجريبي',cost:1000,choice:'asset',funding:'supplier',supplier:'مورد تجريبي',supplier_ref:'INV-1',type:'جهاز',default_years:5,default_rate:20,life_years:5,rate:20,monthly:16.67,months:60,start_date:'2026-12-19',by:'المحاسب',status:'pending'};
    window.SSMPDDb=new Proxy({client:{rpc:async(fn,a)=>({error:null,data:a.p_action==='pending'?{can_review:window.__me==='fm',items:[Object.assign({mine:window.__me==='acc'},item)]}
      :{can_create:true,suppliers:[{id:'s1',name:'مورد تجريبي'}],types:[{id:'t1',name:'جهاز تجريبي',life_years:5}],expense_accounts:[]}})}},{get:(t,k)=>k in t?t[k]:()=>Promise.resolve({})});
    window.SSMPDLazy={script:list=>Promise.all(list.map(u=>new Promise((res,rej)=>{const s=document.createElement('script');s.textContent=window.__src[u.split('?')[0]]||'';document.body.appendChild(s);res();})))};
    window.SSMPDFinanceCash={helpers:{}};
  });
  await p.evaluate(s=>{window.__src=s;},{'assets/js/finance/finance-asset-choice.js':fs.readFileSync('assets/js/finance/finance-asset-choice.js','utf8')});
  for(const s of layers)await p.addScriptTag({content:fs.readFileSync(s,'utf8')+'\n//# sourceURL='+s});
  await p.evaluate(()=>{const esc=v=>String(v==null?'':v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    window.__h={esc,money:n=>(Number(n)||0).toFixed(2),table:(hd,rows)=>'<table>'+rows.map(r=>'<tr>'+r.map(c=>'<td>'+c+'</td>').join('')+'</tr>').join('')+'</table>',stamp:()=>'',auditList:()=>'',auditName:()=>'',
      btn:(a,id,t)=>'<button type="button" class="btn ghost sm" data-fin-action="'+a+'" data-id="'+esc(id||'')+'">'+esc(t)+'</button>',
      field:(n,l,t,v,x)=>'<label class="fc-field">'+esc(l)+'<input name="'+n+'" type="'+(t||'text')+'" value="'+esc(v||'')+'" '+(x||'required')+'></label>',
      select:(n,l,o)=>'<label class="fc-field">'+esc(l)+'<select name="'+n+'" required><option value="">اختر</option>'+o.map(x=>'<option value="'+esc(x[0])+'">'+esc(x[1])+'</option>').join('')+'</select></label>',
      modal:(title,body)=>{const r=document.createElement('div');r.className='modal-backdrop fc-modal';r.innerHTML='<section class="modal"><h3 id="fc-modal-title">'+esc(title)+'</h3><button type="button" class="modal-close">×</button><form class="fc-form">'+body+'</form></section>';document.body.appendChild(r);r.querySelector('.modal-close').onclick=()=>r.remove();}};});
  const D=me=>({me,can_create:true,can_review:me==='fm',active_shifts:[],employment_contracts:[],business_requests:[],fixed_assets:[],legacy_assets:[]});
  const render=me=>p.evaluate(D=>{window.__me=D.me;document.getElementById('host').innerHTML=window.SSMPDFinanceControls.panel('assets',D,window.__h);},D(me));
  const visible=a=>p.$eval('#host [data-fin-action="'+a+'"]',e=>{const r=e.getBoundingClientRect();return getComputedStyle(e).display!=='none'&&r.width>0&&r.height>0;}).catch(()=>false);
  const press=(me,a,id='')=>p.evaluate(([D,a,id])=>{window.__me=D.me;return window.SSMPDFinanceControls.act(a,id,D,window.__h);},[D(me),a,id]);
  const title=()=>p.$eval('.asch-back h3',e=>e.textContent).catch(()=>null);
  const shut=async()=>{await p.click('.asch-back [data-asch-close]');assert.equal(await p.$('.asch-back'),null,'✕ closes');};
  for(const me of ['acc','fm']){
    await render(me);
    for(const a of ['asset-choice','asset-types','asset-pending'])assert.equal(await visible(a),true,me+': «'+a+'» visible on «الأصول»');
    assert.equal(await visible('business-new'),true,me+': «تسجيل طلب» still there');
    assert.equal(await p.$$eval('#host [data-asch-entry]',x=>x.length),1,'one entry row');
  }
  await render('acc');
  assert.equal(await press('acc','asset-choice'),true);await p.waitForSelector('.asch-back [data-fund]');assert.equal(await title(),'مصروف أو أصل ثابت');
  assert.equal(await p.$eval('.asch-back [data-fund]',e=>e.value),'supplier');await shut();
  assert.equal(await press('acc','asset-types'),true);await p.waitForSelector('.asch-back [data-q]');assert.match(await title(),/معدلات الإهلاك/);await shut();
  assert.equal(await press('acc','asset-pending'),true);await p.waitForSelector('.asch-back .asch-item');assert.equal(await p.$('.asch-back [data-yes]'),null,'the maker gets no «اعتمد»');await shut();
  await render('fm');
  assert.equal(await press('fm','asset-pending'),true);await p.waitForSelector('.asch-back .asch-item');assert.match(await title(),/تصنيفات مستنية الاعتماد/);
  assert.ok(await p.$('.asch-back [data-yes]'),'the financial manager reaches «اعتمد»');await shut();
  // #1633's button in the old form, in this order
  await render('acc');await press('acc','business-new','assets');
  await p.evaluate(()=>{const f=document.querySelector('.fc-modal form');f.elements.kind.value='asset';f.elements.kind.dispatchEvent(new Event('change'));});
  await p.click('.fc-modal [data-asset-credit]');await p.waitForSelector('.asch-back [data-fund]');
  assert.equal(await p.$('.fc-modal'),null,'old form closed');assert.equal(await title(),'مصروف أو أصل ثابت');await shut();
  assert.deepEqual(errs,[]);await b.close();
  console.log('assets-tab-buttons-order-ui: OK ('+layers.length+' layers in index.html order)');
})().catch(e=>{console.error(e);process.exit(1);});
