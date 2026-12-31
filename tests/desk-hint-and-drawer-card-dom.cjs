// ci:fast
// 1) «الرقم ده عليه ملف تاني» shows only when it is true: .po-hint had display:block, which beats the hidden attribute.
// 2) «عهدة درج الاستقبال»: the white card goes under the blue header, never inside it (white text on white), whether or not the expenses bar is there first.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{const css=fs.readFileSync('assets/css/styles.css','utf8').split('\n').filter(l=>l.startsWith('.po-hint')).join('\n');
 let w=new JSDOM('<style>'+css+'</style><small class="po-hint" hidden>x</small><small class="po-hint">y</small>').window;const show=[...w.document.querySelectorAll('.po-hint')].map(e=>w.getComputedStyle(e).display);assert.deepEqual(show,['none','block']);
 for(const [bar,want,inside] of [['','rx-header',''],['<div data-rse></div>','rse',''],['','rx-header','<div data-rse></div>']]){
  w=new JSDOM('<div id="h"><div class="rx-header"><h2>x</h2>'+inside+'<div class="rx-actions"></div></div>'+bar+'<section></section></div>',{runScripts:'outside-only',url:'https://x.test/'}).window;const d=w.document;
  w.SSMPDDb={client:{rpc:async()=>({data:{float:{id:'F',name:'عهدة درج الاستقبال',target:1000,max:300},balance:800,spent:200,shift:{shift_id:'S',cash:50},items:[],moves:[],receivers:[],can_spend:true}})}};
  w.eval(fs.readFileSync('assets/js/reception/reception-drawer-float.js','utf8'));w.SSMPDDrawerFloat.decorate({host:d.getElementById('h'),data:{workspace:{mode:'live'}}},'operations');await sleep(30);
  const card=d.querySelector('[data-rdf]');assert(card,'the card is there');assert.equal(card.closest('.rx-header'),null,'not inside the header');const p=card.previousElementSibling;assert.equal(want==='rse'?p.hasAttribute('data-rse'):p.classList.contains('rx-header'),true,want);}
 w=new JSDOM('<div id="h"><div class="rx-header"><div class="rx-actions"></div></div><section></section></div>',{runScripts:'outside-only',url:'https://x.test/'}).window;
 w.SSMPDDb={client:{rpc:async()=>({data:{open:true,allowance:500,spent:0,threshold:100,expenses:[],categories:[]}})}};w.eval(fs.readFileSync('assets/js/reception/reception-shift-expenses.js','utf8'));
 w.SSMPDShiftExpenses.decorate({host:w.document.getElementById('h'),data:{workspace:{mode:'live'}}},'operations');await sleep(30);const bar=w.document.querySelector('[data-rse]');assert(bar,'the expenses bar is there');assert.equal(bar.closest('.rx-header'),null,'the expenses bar is not inside the header either');
 console.log('PASS the phone hint and the drawer card');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
