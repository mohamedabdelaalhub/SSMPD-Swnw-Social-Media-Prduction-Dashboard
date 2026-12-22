// ci:fast
// «مشكلتك اتحلت؟» — the real assets/js/modification-request.js with a mocked server. Every new button is clicked: the badge on the
// top-bar button, «أيوه، اتحلت», «لسه فيه مشكلة», «رجوع», «ابعت على نفس الطلب» (short text refused; server refusal shown; reopen calls the
// existing notify function), «إزاي؟», the managers' three counters as filters, ✕. A server without the new RPC shows nothing new.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const SRC=fs.readFileSync('assets/js/modification-request.js','utf8');
const ITEM=(n,o)=>Object.assign({id:'r'+n,number:n,created_by_name:'موظف تجريبي',screen_label:'شاشة تجريبية',body:'زرار تجريبي مش شغال '+n,status:'done',status_note:'اتظبط',mail_status:'sent',created_at:'2030-01-01T08:00:00Z'},o||{});
const FU=(n,state,o)=>Object.assign({id:'r'+n,number:n,round:'2030-01-01T09:00:00.000001+00:00',state,rounds:[]},o||{});
function mk(o){
 const dom=new JSDOM('<body><div id="app-root"><div class="topbar"><div class="topbar-tools"></div></div></div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[];
 w.SSMPDAuth={currentAdmin:{id:'a3',name:'موظف تجريبي'}};
 const rpc=(n,a)=>{calls.push([n,a]);const f=o.rpc[n];if(f===undefined)return Promise.resolve({data:null,error:{message:'function not found'}});
  const v=typeof f==='function'?f(a):f;return Promise.resolve(v&&v.__err?{data:null,error:{message:v.__err}}:{data:v,error:null});};
 w.SSMPDDb={client:{rpc,functions:{invoke:(n,{body})=>{calls.push(['fn:'+n,body]);return Promise.resolve({data:{status:'sent'},error:null});}}}};
 w.eval(SRC);
 const D=w.document,P=()=>D.querySelector('[data-mr-panel]');
 return {w,D,P,calls,n:x=>calls.filter(c=>c[0]===x),click:s=>{const b=P().querySelector(s);assert.ok(b,'button '+s);b.click();}};
}
(async()=>{
 // employee: one reply waiting, one still inside the 10 minutes
 let state='ask',refuse=null;
 const t=mk({rpc:{modification_request_mine:()=>({is_manager:false,used_today:0,daily_limit:20,items:[ITEM(1,state==='still'?{status:'in_progress'}:{}),ITEM(2)]}),
  modification_request_followups:()=>({items:[FU(1,state,state==='still'?{rounds:[{answer:'still',text:'لسه بيلف',reply:'اتظبط',at:'2030-01-01T09:20:00Z'}]}:{}),FU(2,'wait')],counts:{due:state==='ask'?1:0}}),
  modification_request_followup_answer:a=>{if(refuse)return {__err:refuse};state=a.p_answer;return {number:1,state};}}});
 await sleep(20);
 const btn=t.D.getElementById('modreq-btn');assert.equal(btn.querySelector('.mr-dot').textContent,'1','badge');
 btn.click();await sleep(20);
 assert.match(t.P().textContent,/طلباتي/,'badge opens «طلباتي»');assert.equal(t.P().querySelectorAll('.mr-ask').length,1,'only the due one is asked');
 assert.ok(t.P().querySelector('.mr-how summary'),'إزاي؟');
 t.click('[data-mr-act="still"]');t.click('[data-mr-act="cancel-still"]');assert.equal(t.P().querySelector('[data-mr-still]'),null);
 t.click('[data-mr-act="still"]');t.click('[data-mr-act="send-still"]');await sleep(10);
 assert.match(t.P().textContent,/3 حروف على الأقل/);assert.equal(t.n('modification_request_followup_answer').length,0);
 const ta=t.P().querySelector('[data-mr-still]');ta.value='لسه بيلف';ta.dispatchEvent(new t.w.Event('input',{bubbles:true}));
 refuse='حالة الطلب اتغيّرت';t.click('[data-mr-act="send-still"]');await sleep(20);
 assert.match(t.P().textContent,/حالة الطلب اتغيّرت/);assert.equal(t.P().querySelector('[data-mr-still]').value,'لسه بيلف','text kept');
 refuse=null;const send=t.P().querySelector('[data-mr-act="send-still"]');send.click();send.click();await sleep(30);
 const sent=t.n('modification_request_followup_answer');assert.equal(sent.length,2,'double tap sends once');
 assert.deepEqual({...sent[1][1]},{p_id:'r1',p_answer:'still',p_text:'لسه بيلف',p_round:'2030-01-01T09:00:00.000001+00:00'});
 assert.equal(t.n('fn:modification-request-notify').length,1,'the usual alert');
 assert.match(t.P().textContent,/رجّعت الطلب #1/);assert.match(t.P().textContent,/رد الإدارة وقتها: اتظبط/);assert.equal(btn.querySelector('.mr-dot'),null,'badge cleared');
 assert.doesNotMatch(t.P().textContent,/[٠-٩]/);
 t.click('[data-mr-close]');assert.ok(t.D.querySelector('[data-mr-pop]').hidden);
 // solve
 state='ask';btn.click();await sleep(20);if(!t.P().querySelector('[data-mr-act="solved"]')){t.click('[data-mr-go="mine"]');await sleep(20);}
 t.click('[data-mr-act="solved"]');await sleep(30);assert.equal(t.n('modification_request_followup_answer').at(-1)[1].p_answer,'solved');
 assert.match(t.P().textContent,/قلت إنها اتحلت/);assert.equal(t.n('fn:modification-request-notify').length,1,'solved alerts nobody');

 // manager: counters filter
 const m=mk({rpc:{modification_request_mine:{is_manager:true,items:[]},
  modification_request_list:{counts:{all:3},items:[ITEM(1),ITEM(2,{status:'in_progress'}),ITEM(3)]},
  modification_request_followups:a=>a.p_all?{items:[FU(1,'solved'),FU(2,'still',{rounds:[{answer:'still',text:'لسه',reply:'',at:'2030-01-01T09:20:00Z'}]}),FU(3,'wait')],counts:{solved:1,still:1,unconfirmed:1}}:{items:[],counts:{due:0}}}});
 await sleep(10);m.D.getElementById('modreq-btn').click();await sleep(20);m.click('[data-mr-go="all"]');await sleep(20);
 const shown=()=>[...m.P().querySelectorAll('[data-mr-item]')].map(x=>x.querySelector('.mr-row b').textContent).join();
 assert.equal(shown(),'#1,#2,#3');assert.match(m.P().textContent,/الموظف: لسه/);
 for(const [k,want] of [['solved','#1'],['still','#2'],['unconfirmed','#3']]){m.click('[data-mr-ff="'+k+'"]');await sleep(20);assert.equal(shown(),want,k);}
 m.click('[data-mr-ff="unconfirmed"]');await sleep(20);assert.equal(shown(),'#1,#2,#3','second tap clears');

 // server not migrated yet: nothing new, nothing broken
 const u=mk({rpc:{modification_request_mine:{is_manager:false,items:[ITEM(1)]}}});await sleep(20);
 u.D.getElementById('modreq-btn').click();await sleep(20);u.click('[data-mr-go="mine"]');await sleep(20);
 assert.equal(u.P().querySelector('.mr-ask,.mr-err'),null);assert.equal(u.D.querySelector('.mr-dot'),null);
 console.log('modification-followups-dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
