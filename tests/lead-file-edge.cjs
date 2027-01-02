// ci:fast
// Which patient file a lead gets (2026-12-31): two files on one phone → «قديم», linked only to the one with the lead's name (before: «جديد», no link);
// a corrected name / phone looks the file up again instead of keeping the old person's. The four REAL edge functions over a small in-memory database.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),vm=require('vm'),{stripTypeScriptTypes}=require('module');
const src=f=>stripTypeScriptTypes(fs.readFileSync(path.join(__dirname,'../supabase/functions',f,'index.ts'),'utf8').replace(/^import .*;\n/gm,''));
const MUM={id:'mum',full_name:'أم تجربة أولى',phone_normalized:'+201000000001',branch_id:'b',status:'active'},SON={...MUM,id:'son',full_name:'إبن تجربة تاني'},FAR={...MUM,id:'far',branch_id:'other'};
async function call(fn,body,{patients=[MUM],lead,failPatients=false}={}){let handler;const out={writes:[],rpc:null},DB={admins:[{id:'a',role:'reception',active:true,user_id:'u',admin_extra_roles:[]}],admin_extra_roles:[],admin_branches:[],patients,leads:lead?[lead]:[]};
 const from=t=>{let d=DB[t]||[],w=null,one=false;const q=new Proxy({},{get:(_,k)=>k==='then'?(a,b)=>Promise.resolve(res()).then(a,b):(...a)=>{if(k==='eq')d=d.filter(r=>r[a[0]]===a[1]);if(k==='neq')d=d.filter(r=>r[a[0]]!==a[1]);if(k==='insert'||k==='update'){w=a[0];if(t==='leads')out.writes.push(w);}if(k==='single'||k==='maybeSingle')one=true;return q;}});
  const res=()=>t==='patients'&&failPatients?{data:null,error:{message:'timeout'}}:w?{data:{id:'new',...w},error:null}:one?(d.length>1?{data:null,error:{message:'multiple rows'}}:{data:d[0]||null,error:null}):{data:d,error:null,count:0};return q;};
 const client={auth:{getUser:async()=>({data:{user:{id:'u'}},error:null})},from,rpc:(n,a)=>{if(n==='rpc_update_lead_details')out.rpc=a;const r=Promise.resolve({data:n==='branch_read_ids'?['b']:n==='write_branch_id'?'b':{},error:null});r.single=()=>r;return r;}};
 vm.runInNewContext(src(fn),{Request,Response,Headers,URL,console,Date,Set,Map,Deno:{env:{get:()=>'x'},serve:f=>handler=f},createClient:()=>client});
 const r=await handler(new Request('https://t.invalid',{method:'POST',headers:{Authorization:'Bearer t','content-type':'application/json'},body:JSON.stringify(body)}));out.status=r.status;out.body=await r.json();return out;}
(async()=>{const P='01000000001',link=w=>[w.patient_id,w.patient_type];
 const create=async(name,o)=>link((await call('leads-create',{customer_name:name,phone:P,source:'phone'},o)).writes[0]);
 assert.deepEqual(await create('عميل'),['mum','existing'],'one file on the phone: as before');assert.deepEqual(await create('عميل',{patients:[]}),[null,'new']);assert.deepEqual(await create('عميل',{patients:[FAR]}),[null,'new'],'another branch is not looked at');
 assert.deepEqual(await create('عميل',{patients:[MUM,SON]}),[null,'existing'],'two files, no clear name');assert.deepEqual(await create('ابن تجربة',{patients:[MUM,SON]}),['son','existing'],'two files, one has the name');
 assert.deepEqual(await create('أم تجربة',{patients:[MUM,{...MUM,id:'old',status:'archived'}]}),['mum','existing'],'the active file before an archived copy');
 let r=await call('leads-create',{customer_name:'عميل',phone:P,source:'phone'},{failPatients:true});assert.equal(r.status,500);assert.equal(r.writes.length,0,'a failed search is said, not written as «جديد»');
 r=await call('leads-bulk-create',{leads:[{customer_name:'ابن تجربة',phone:P}]},{patients:[MUM,SON]});assert.deepEqual(link(r.writes[0]),['son','existing']);
 r=await call('leads-complete-missing-data',{lead_id:'l',customer_name:'ابن تجربة تاني',phone:P,interested_service:'checkup'},{patients:[MUM,SON],lead:{id:'l',current_status:'missing_data',branch_id:'b'}});assert.deepEqual(link(r.writes[0]),['son','existing']);
 const L={id:'l',current_status:'new',branch_id:'b',patient_id:'mum',patient_type:'existing',customer_name:'ابن تجربة تاني',phone_normalized:'+201000000001'};
 const edit=async(name,phone,o={})=>{const x=await call('leads-update-details',{lead_id:'l',customer_name:name,phone,source:'phone'},{...o,lead:{...L,...o.lead}});assert.equal(x.status,200,JSON.stringify(x.body));return [x.rpc.p_patient_id,x.rpc.p_patient_type];};
 assert.deepEqual(await edit('شخص تالت','01000000009'),[null,'new'],'another person on another phone loses the old link');assert.deepEqual(await edit('ابن تجربة تاني كبير',P,{patients:[MUM,SON]}),['son','existing'],'a corrected name finds its own file');
 assert.deepEqual(await edit('أم تجربة أولى','01000000009'),['mum','existing'],'the file carries the new name: the link stays when the phone changes');assert.deepEqual(await edit(L.customer_name,P),['mum','existing'],'nothing about the person changed');
 assert.deepEqual(await edit('شخص تالت','01000000009',{lead:{current_status:'booked_on_system'}}),['mum','existing'],'a booked lead keeps its link');assert.deepEqual(await edit('عميل',P,{lead:{patient_id:null,patient_type:'new'}}),['mum','existing'],'no link yet: looked up as before');
 console.log('PASS a lead gets the file of its own name; several files are never «جديد»; corrections look again');
})().catch(e=>{console.error(e);process.exit(1);});
