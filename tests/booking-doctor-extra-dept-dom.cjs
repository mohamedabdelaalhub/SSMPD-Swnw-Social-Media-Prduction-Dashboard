// ci:fast
// Booking doctor picker + EXTRA departments (owner relay 2026-12-16 «ممكن نضيف دكتور داليا سعيد في تخصص الاسنان»; staff: in «تعديل
// الحجز» with «الاسنان» picked FIRST the doctor list showed home-department dentists only). Real reception-workspace.js, live mode,
// reception role (rule 9); snapshot provider_departments / provider_restricted as the server sends them.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const services=[{id:'lz',code:'LZ1',name:'ليزر دايود 1000 نبضة',department:'الجلدية والتجميل',price:900,minutes:20},
 {id:'peel',code:'PEEL',name:'تقشير بارد',department:'الجلدية والتجميل',price:500,minutes:20},
 {id:'kj',code:'KJ',name:'كشف جلدية',department:'الجلدية والتجميل',price:300,minutes:15},
 {id:'ort',code:'ORT1',name:'تركيب تقويم ثابت',department:'الاسنان',price:9000,minutes:30},
 {id:'fil',code:'FIL1',name:'حشو عصب',department:'الاسنان',price:700,minutes:30},{id:'kd',code:'KD',name:'كشف اسنان',department:'الاسنان',price:200,minutes:15}];
const providers=[{id:'dalia',name:'د.داليا',department:'الجلدية والتجميل'},{id:'derm2',name:'د.جلدية تاني',department:'الجلدية والتجميل'},{id:'dent',name:'د.أسنان',department:'الاسنان'}];
const later={id:'ap-later',provider_id:'dalia',patient_id:'pt',service_id:'ph',service_later:true,status:'booked',starts_at:new Date(Date.now()+3600e3).toISOString(),ends_at:new Date(Date.now()+5400e3).toISOString()};
const snap={workspace:{id:'w',mode:'live'},can_manage:true,patients:[{id:'pt',file_no:'1',name:'مريض'}],services,providers,
 basic_service_ids:['kj','kd'],availability:[{provider_id:'dalia',starts_at:new Date(Date.now()+86400e3).toISOString(),ends_at:new Date(Date.now()+86400e3+8*3600e3).toISOString()}],
 appointments:[],visits:[],orders:[],packages:[],catalog_unavailable:[],consultation_scopes:{},
 provider_departments:{dalia:['الاسنان']},provider_service_scopes:{dalia:['LZ1','ORT1']},
 provider_restricted:{dalia:{'الجلدية والتجميل':['LZ1'],'الاسنان':['ORT1']}},service_later:[{id:'ph',code:'LATER-1',name:'الخدمة تتحدد عند الحضور',department:'الجلدية والتجميل',minutes:30,price:0,placeholder:true}]};
const rd={day:'2026-11-26',basic_services:1,doctors:[{id:'dalia',name:'د.داليا',department:'الجلدية والتجميل',own_services:1,basic_services:1,agreements:1,availability_14d:3,ready:true,restricted:['الاسنان','الجلدية والتجميل']},
 {id:'derm2',name:'د.جلدية تاني',department:'الجلدية والتجميل',own_services:2,basic_services:1,agreements:1,availability_14d:3,ready:true}]};
const boot=async(role,extra)=>{const d=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only'}),w=d.window,errors=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'me',role}};w.SSMPDRoles={canSeeTab:()=>true};const sent=[];
 const s=JSON.parse(JSON.stringify(snap));Object.assign(s,extra||{});
 w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async()=>JSON.parse(JSON.stringify(s)),receptionCommand:async(ws,a,p)=>{sent.push({a,p});return {id:'new'};},client:{rpc:async(n)=>n==='clinic_reception_booking_readiness'?{data:rd,error:null}:{data:null,error:{message:'x'}}}};
 w.eval(fs.readFileSync('assets/js/reception/reception-service-later.js','utf8'));w.eval(fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'));
 const q=x=>w.document.querySelector(x),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Wait failed');};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));const skip=q('[data-guide-skip]');if(skip)skip.click();
 return {w,q,wait,errors,sent};};

// «تعديل الحجز» / «حجز موعد»: the department picked FIRST — the doctor list includes doctors whose EXTRA department it is
for(const restricted of [true,false]){const {w,q,wait,errors}=await boot('reception',restricted?{}:{provider_restricted:{}});
 q('[data-rx-section="appointments"]').click();await new Promise(r=>setTimeout(r,30));q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal'));
 const opts=n=>[...q('.rx-modal [name="'+n+'"]').options].filter(o=>o.value).map(o=>o.value).sort();
 const dept=q('.rx-modal [data-rx-dept]'),svc=q('.rx-modal [name="service_id"]'),set=(el,v)=>{el.value=v;el.dispatchEvent(new w.Event('change',{bubbles:true}));};
 set(dept,'الاسنان');
 assert.deepEqual(opts('provider_id'),['dalia','dent'],'الاسنان picked first, no service yet: her extra department lists her');
 set(svc,'kd');assert.deepEqual(opts('provider_id'),['dalia','dent'],'basic dental service: open to her');
 set(svc,'ort');assert.deepEqual(opts('provider_id'),['dalia','dent'],'ortho: her');
 set(svc,'fil');assert.deepEqual(opts('provider_id'),restricted?['dent']:['dalia','dent'],restricted?'non-ortho: the restriction keeps her out':'no restriction: every service of her extra department');
 set(dept,'الجلدية والتجميل');set(svc,'');assert.deepEqual(opts('provider_id'),['dalia','derm2'],'home department unchanged');
 assert.ok(!opts('provider_id').includes('dent'),'the dentist is not listed under الجلدية');
 assert.deepEqual(errors,[]);}
console.log('PASS doctor picker extra department (live, reception): الاسنان first → Dr Dalia (extra dept) listed with no service / basic / ortho; non-ortho hidden while restricted; home department unchanged');
process.exitCode=0;setTimeout(()=>process.exit(0),10);
})().catch(e=>{console.error(e);process.exit(1);});
