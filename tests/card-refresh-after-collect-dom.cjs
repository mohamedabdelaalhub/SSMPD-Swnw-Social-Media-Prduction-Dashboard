// ci:fast
// The opened booking card: after a saved collection «تحصيل 400» goes at once and the row comes back from fresh data (the hidden board used to keep the old amount
// for up to a minute). On the board's own screen, and for a command that is not about money, nothing is reloaded.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{const w=new JSDOM('<body><div id="host"><article data-tl-card="a1"><footer></footer></article><div data-bco-holder hidden><div data-journey-root></div></div></div></body>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document;
 let due=400,shown=400,loading=false,loads=0,free=null;const host=d.getElementById('host');
 w.SSMPDReception={ctx:()=>({host,data:{workspace:{mode:'live'},appointments:[{id:'a1',status:'arrived',starts_at:new Date().toISOString()}]}})};w.SSMPDReceptionModules={panel:()=>''};
 w.SSMPDTodayOps={ready:()=>!loading,appointments:()=>[{id:'a1'}],actions:()=>[{name:'call',id:'a1',label:'نادي'},...(shown>0?[{name:'collect_due',id:'a1',label:'تحصيل '+shown}]:[])],press:()=>true,
  reload:()=>{loads++;loading=true;return new Promise(r=>{free=()=>{shown=due;loading=false;r();};});}};
 w.eval(fs.readFileSync('assets/js/reception/reception-card-ops.js','utf8'));const O=w.SSMPDBookingCardOps,row=()=>[...d.querySelectorAll('[data-bco-press]')].map(b=>b.textContent).join('|');
 O.scan();await sleep(20);assert.equal(row(),'نادي|تحصيل 400');
 O.saved('book');O.saved('confirm');assert.equal(loads,0);
 due=250;O.saved('collect');assert.equal(row(),'نادي','the old amount is gone before the new one is known');await sleep(400);assert.equal(row(),'نادي','and does not come back from old data');free();await sleep(200);assert.equal(row(),'نادي|تحصيل 250','a part payment: the rest');
 due=0;O.saved('collect_multi');free();await sleep(200);assert.equal(row(),'نادي');assert.equal(loads,2);
 d.querySelector('[data-bco-holder]').remove();O.saved('collect');assert.equal(loads,2,'the board itself is on screen: it refreshes by its own rules');
 const ws=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8');assert.match(ws,/function command\(action,payload,token\).{0,1600}SSMPDBookingCardOps\.saved\(action\)/s);
 console.log('PASS the card forgets the old amount once it is paid');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
