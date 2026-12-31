// ci:fast
// «الحساب الجاري بين الفروع»: when the list fails the section says so with «جرّب تاني» instead of vanishing; for a person without the right (42501) it stays hidden.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
(async()=>{const tick=()=>new Promise(r=>setTimeout(r,10));
 const run=async(answers)=>{const dom=new JSDOM('<!doctype html><body><main id="m"></main></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document;
  w.SSMPDMoney={format:String};w.SSMPDFinanceControls={panel:()=>'<p>prior</p>'};w.SSMPDDb={client:{rpc:async n=>n==='branches_context'?{data:{branches:[{id:'a',name_ar:'أ'},{id:'b',name_ar:'ب'}]}}:answers.shift()}};
  w.eval(fs.readFileSync('assets/js/finance/finance-interbranch-moves.js','utf8'));d.getElementById('m').innerHTML=w.SSMPDFinanceControls.panel('shifts',{can_create:true,finance_accounts:[{code:'5'}],registers:[]});await tick();await tick();return d.querySelector('[data-ib-slot]');};
 let s=await run([{error:{code:'42803',message:'aggregate function calls cannot be nested'}},{data:{moves:[],balances:[]}}]);
 assert.equal(s.hidden,false);assert.match(s.textContent,/تعذر تحميل/);assert.ok(!/aggregate/.test(s.textContent));
 s.querySelector('[data-ib-retry]').click();await tick();await tick();assert.ok(s.querySelector('[data-ib-new]'),'the second try opens it');
 s=await run([{error:{code:'42501',message:'x'}}]);assert.equal(s.hidden,true);
 console.log('PASS interbranch section: failed list says so and can be tried again; no right = hidden.');
})().catch(e=>{console.error(e);process.exitCode=1;});
