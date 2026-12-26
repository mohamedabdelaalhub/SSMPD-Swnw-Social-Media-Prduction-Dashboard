// ci:fast
// «تحصيل عند الوصول» — the patient is known from the visit (owner 2026-12-05 «دا يلخبط»): the REAL «تسجيل تحصيل» window
// (reception-services.js + select-search.js + the real reception modal), as the RECEPTION role on the LIVE workspace:
//   - no empty «اكتب للبحث…» box and no list: one fixed line «الفلوس دي هتتسجّل على ملف: <name> · <file no>»;
//   - the patient value is still sent with «حفظ» (collect for that patient);
//   - «تغيير المريض» shows the list again WITH its search, labelled «الفلوس دي هتتسجّل على ملف:»; ✕ closes (rule 10).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=30)=>new Promise(r=>setTimeout(r,ms));
function realModal(w){const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),i=src.indexOf('function modal(title,body,save,onSaved,opts)'),j=src.indexOf('return root;}',i)+'return root;}'.length;
 w.eval('var host=null;function load(){} function friendly(e){return e;} function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}'+src.slice(i,j)+';window.__modal=modal;');return w.__modal;}
(async()=>{
 const dom=new JSDOM('<main></main>',{url:'https://rx.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document,errors=[],sent=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert '+m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0,canSeeTab:()=>true};w.SSMPDToast={show:()=>{}};
 w.SSMPDDb={client:{rpc:async()=>({data:null,error:null})}};
 for(const f of ['select-search','reception/reception-services','reception/arrival-collect'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const modal=realModal(w);
 const patients=Array.from({length:12},(_,i)=>({id:'p'+i,name:'مريض تجريبي '+i,file_no:'P-2026-00'+(1000+i)}));
 const esc=s=>String(s==null?'':s);
 const field=(n,l,t,v,x)=>'<label>'+l+'<input name="'+n+'" type="'+(t||'text')+'" value="'+(v==null?'':v)+'" '+(x||'')+'></label>';
 const select=(n,l,opts,v)=>'<label>'+l+'<select name="'+n+'"><option value="">اختر</option>'+(opts||[]).map(o=>'<option value="'+o[0]+'"'+(o[0]===v?' selected':'')+'>'+o[1]+'</option>').join('')+'</select></label>';
 const c={workspace:'ws-live',data:{workspace:{id:'ws-live',mode:'live'},patients,shifts:[{id:'s1',register_id:'r1',status:'open'}],registers:[{id:'r1',name:'خزنة الاستقبال'}],invoices:[],packages:[]},
  esc,money:n=>Number(n).toFixed(2),field,select,modal,btn:(a,id,l)=>'<button data-rx-action="'+a+'" data-id="'+id+'">'+l+'</button>',
  lookup:(k,id,col)=>{const r=(c.data[k]||[]).find(x=>x.id===id);return r?(col?r[col]:(r.name||'')):'';},command:(a,p)=>{sent.push([a,JSON.parse(JSON.stringify(p))]);return Promise.resolve({ok:true});},load:()=>{}};
 // the «حصّل» of «تحصيل عند الوصول» when nothing is executed yet → credit for the visit's patient
 const info={visit_id:'v7',patient_id:'p7',patient_name:'مريض تجريبي 7',file_no:'P-2026-001007',to_collect:400,invoice_ids:[],lines:[]};
 const AC=w.SSMPDArrivalCollect,collectNow=AC._t.collectNow;   // what «حصّل» in «تحصيل عند الوصول» runs
 const how=collectNow(c,info);
 await wait(80);
 const M=()=>d.querySelector('.rx-modal'),f=M().querySelector('form'),sel=f.elements.patient_id,lab=sel.closest('label'),who=M().querySelector('[data-ac-who]');
 assert.equal(how,'credit');assert.match(M().querySelector('#rx-title').textContent,/تحصيل عند الوصول/);
 assert.ok(who,'fixed patient line');assert.equal(who.querySelector('span').textContent,'الفلوس دي هتتسجّل على ملف:');assert.equal(who.querySelector('b').textContent,'مريض تجريبي 7 · P-2026-001007');assert.equal(who.querySelector('[data-ac-who-change]').textContent,'تغيير المريض');
 assert.equal(lab.hidden,true,'the list + its «اكتب للبحث…» box are hidden');assert.equal(sel.value,'p7');
 assert.ok(lab.querySelector('[data-ss-q]'),'the search box exists (rule 12) — only hidden');
 assert.equal(f.elements.amount.value,'400');
 // «تغيير المريض» → the list with its search, clearer label
 who.querySelector('[data-ac-who-change]').click();await wait(20);
 assert.equal(lab.hidden,false);assert.equal(who.hidden,true);assert.match(lab.textContent,/^الفلوس دي هتتسجّل على ملف:/);
 const q=lab.querySelector('[data-ss-q]');q.value='تجريبي 3';q.dispatchEvent(new w.Event('input',{bubbles:true}));await wait(20);
 assert.ok(Array.from(sel.options).some(o=>o.value==='p3'),'search finds another patient');
 q.value='';q.dispatchEvent(new w.Event('input',{bubbles:true}));await wait(20);sel.value='p7';sel.dispatchEvent(new w.Event('change',{bubbles:true}));assert.equal(sel.value,'p7');
 // «حفظ» sends the collect for the visit's patient
 if(f.elements.method){f.elements.method.value='cash';f.elements.method.dispatchEvent(new w.Event('change',{bubbles:true}));}
 if(f.elements.shift_id)f.elements.shift_id.value='s1';
 f.requestSubmit?f.requestSubmit():f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(80);
 const col=sent.find(x=>x[0]==='collect');assert.ok(col,'collect sent: '+JSON.stringify(sent));assert.equal(col[1].patient_id,'p7');assert.equal(+col[1].amount,400);assert.equal(col[1].visit_id,'v7','the payment names its visit');
 // ✕ closes (rule 10)
 collectNow(c,info);await wait(80);assert.ok(M().querySelector('.modal-close'));M().querySelector('.modal-close').click();await wait(20);assert.equal(M(),null);
 assert.deepEqual(errors,[]);
 console.log('PASS «تحصيل عند الوصول» (reception, live): patient known → fixed line «الفلوس دي هتتسجّل على ملف: …» (no empty search box), value still sent; «تغيير المريض» opens the list with its search; ✕ closes.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
