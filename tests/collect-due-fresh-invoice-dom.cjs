// ci:fast
// check L-F11: «تشغيل اليوم» refreshes its own board, but the list of invoices is the one loaded when the screen was opened. «حصّل» for a
// service executed after that used to answer «افتح التحصيل والمستلزمات» and leave the board. Now the list is loaded once, then the
// collection window opens; an invoice that is really not there still gives the old message, after one load only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function run(opened,loaded){
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const model={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[{id:'5',patient_id:'p5',patient_name:'مريض تجربة',file_no:'F5',provider_id:'d1',provider_name:'د. تجربة',service_name:'كشف',
  starts_at:new Date().toISOString(),queue_status:'completed',priority:0,wait_minutes:0,can_view_finance:true,visit_id:'v5',patient_due:150,patient_payable_total:150,due_invoices:[{id:'inv5',invoice_no:'5',due:150}]}]};
 const dom=new JSDOM('<main id="host"></main>',{url:'https://board.test/',runScripts:'outside-only'}),w=dom.window,errors=[],toasts=[],opens=[];let loads=0;
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.SSMPDToast={show:m=>toasts.push(m)};
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};
 w.SSMPDDb={client:{rpc:async n=>n==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(model)),error:null}:{data:null,error:{message:'unexpected '+n}}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:(a,id,c)=>{if(a!=='collect-invoice')return false;opens.push([id,c.data.invoices.map(x=>x.id)]);return true;},bookingFields:()=>'',bookingWire:()=>{}};
 w.eval(fs.readFileSync('assets/js/today/today-operations.js','utf8'));
 const host=w.document.querySelector('#host'),mk=data=>({host,workspace:'ws1',data,modal:()=>null,field:()=>'',select:()=>'',load:()=>{loads++;now=mk({invoices:loaded});return Promise.resolve();}});let now=mk({invoices:opened});
 w.SSMPDReception={ctx:()=>now};
 host.innerHTML=w.SSMPDReceptionModules.panel('journey',now);for(let n=0;n<200&&!host.querySelector('.journey-board');n++)await sleep(10);
 const b=host.querySelector('[data-journey-action="collect_due"][data-id="5"]');assert(b,'the button is on the card');b.click();await sleep(60);assert.deepEqual(errors,[]);w.close();return {opens,loads,toasts};
}
(async()=>{
 let r=await run([],[{id:'inv5'}]);assert.deepEqual(r.opens,[['inv5',['inv5']]],'the collection window opens, with the fresh list');assert.equal(r.loads,1);assert.deepEqual(r.toasts,[]);
 r=await run([{id:'inv5'}],[{id:'inv5'}]);assert.equal(r.opens.length,1);assert.equal(r.loads,0,'a known invoice opens at once');
 r=await run([],[]);assert.equal(r.opens.length,0);assert.equal(r.loads,1,'one load only');assert.match(r.toasts.join(),/التحصيل والمستلزمات/);
 console.log('PASS collect a service executed after the screen was opened: one reload, then the collection window.');process.exit(0); // the board keeps its own refresh timer
})().catch(e=>{console.error(e);process.exit(1);});
