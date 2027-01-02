// ci:fast
// «الزيارات والخدمات»: a visit whose service waits for execution never says «مفيش مستحق» to who has not paid. One server call for the list; no answer → no claim.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{const w=new JSDOM('<body><div id="h"></div></body>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document;let calls=0,answer=null;
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls++;assert.equal(a.p_action,'shares');return answer?{data:{visits:answer}}:{error:new Error('x')};}}};
 for(const f of ['reception-look','reception-got-money'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
 const V=['a','b','c','d','e'],mk=()=>({workspace:'w',esc:x=>String(x),money:n=>n+' ج.م',lookup:(t,i)=>i,data:{patients:V.map(p=>({id:'p'+p,due:p==='e'?90:0})),visits:V.map(v=>({id:v,patient_id:'p'+v,status:'open'})),orders:V.filter(v=>v!=='d').map(v=>({id:'o'+v,visit_id:v,status:'ordered',price:400,quantity:1})),invoices:[]}});
 const L=w.SSMPDReceptionLook,h=d.getElementById('h'),paint=c=>{h.innerHTML=c.data.visits.map(v=>'<p>'+L.oweHtml(c,v,+c.data.patients.find(p=>p.id===v.patient_id).due||0)+'</p>').join('');},read=()=>[...h.children].map(x=>x.textContent);
 answer=[{visit_id:'a',to_collect:400,waiting:400},{visit_id:'b',to_collect:0,waiting:400},{visit_id:'c',to_collect:0,waiting:0,payer:400}];
 paint(mk());assert.deepEqual(read(),['لسه ما اتحسبش','لسه ما اتحسبش','لسه ما اتحسبش','مفيش مستحق','على المريض 90 ج.م']);
 await sleep(20);assert.deepEqual(read(),['على المريض 400 ج.م','مدفوع مقدّم ✓','على الجهة','مفيش مستحق','على المريض 90 ج.م']);assert.equal(calls,1,'one call for the whole list');
 // «التسجيل عند إنهاء الزيارة»: done and waiting for the finish = no invoice yet, and it still owes
 const k=mk();k.data.orders_done=[{order_id:'oa'},{order_id:'ob'}];paint(k);assert.deepEqual(read().slice(0,3),['على المريض 400 ج.م','مدفوع مقدّم ✓','على الجهة'],'a recorded service never hides what is owed');
 const z=mk();z.data.visits[0].status='completed';paint(z);assert.equal(read()[0],'مفيش مستحق');
 console.log('PASS the visits list says who still owes');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
