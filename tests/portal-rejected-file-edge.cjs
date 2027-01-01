// ci:fast
// Portal privacy (2026-12-31): a file the reviewer refused is never listed, never downloaded and never shown as an image of a visible report, however old it is;
// an approved or an older pending one keeps the rule it had (24 hours / approved / hidden). The three REAL edge functions over a small in-memory database.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),vm=require('vm'),{stripTypeScriptTypes}=require('module');
const src=f=>stripTypeScriptTypes(fs.readFileSync(path.join(__dirname,'../supabase/functions',f,'index.ts'),'utf8').replace(/^import .*;\n/gm,''));
const OLD='2026-01-01T00:00:00Z',file=(id,review_status)=>({id,patient_id:'p1',category:'lab_result',file_name:id+'.pdf',uploaded_at:OLD,review_status,drive_file_id:'x'});
const FILES=[file('bad','rejected'),file('good','approved'),file('wait','pending')];
const DB={patient_accounts:[{id:'acc',auth_user_id:'u',status:'active',activation_completed_at:OLD}],patient_account_access:[{account_id:'acc',patient_id:'p1',verification_status:'approved'}],patients:[{id:'p1',patient_code:'P-1',full_name:'Test'}],patient_files:FILES,
 patient_echo_reports:[{id:'e1',patient_id:'p1',created_at:OLD}],patient_echo_report_images:FILES.map(f=>({echo_report_id:'e1',patient_file_id:f.id,patient_files:f}))};
async function call(fn,req){let handler;const query=t=>{let d=DB[t]||[];const q={select:()=>q,order:()=>q,limit:()=>q,is:()=>q,eq:(k,v)=>(d=d.filter(r=>r[k]===v),q),in:(k,v)=>(d=d.filter(r=>v.includes(r[k])),q),range:(a,b)=>(d=d.slice(a,b+1),q),insert:()=>q,update:()=>q,
  maybeSingle:async()=>({data:d[0]||null,error:null}),single:async()=>({data:d[0]||null,error:null}),then:(a,b)=>Promise.resolve({data:d,error:null}).then(a,b)};return q;};
 vm.runInNewContext(src(fn),{Request,Response,Headers,URL,URLSearchParams,TextEncoder,TextDecoder,crypto,console,Date,Set,Map,atob,btoa,fetch:async()=>{throw Error('drive');},Deno:{env:{get:()=>''},serve:f=>handler=f},createClient:()=>({auth:{getUser:async()=>({data:{user:{id:'u',email:'p@test.invalid'}},error:null})},from:query,rpc:async()=>({data:null,error:null})})});
 const r=await handler(req);return {status:r.status,body:await r.json().catch(()=>null)};}
const H={Authorization:'Bearer t','content-type':'application/json'};
(async()=>{
 const list=await call('patient-portal-self-service',new Request('https://t.invalid',{method:'POST',headers:H,body:'{"op":"files"}'}));assert.deepEqual(list.body.files.map(f=>f.id),['good','wait']);
 const dl=id=>call('patient-files-download',new Request('https://t.invalid/?context=portal&file_id='+id,{headers:H}));
 const bad=await dl('bad');assert.equal(bad.status,403);assert.equal(bad.body.error,'FILE_NOT_YET_AVAILABLE_IN_PORTAL');for(const id of ['good','wait'])assert.notEqual((await dl(id)).status,403,id+' passes the gate');
 const docs=await call('patient-portal-documents',new Request('https://t.invalid',{method:'POST',headers:H,body:'{}'}));assert.deepEqual(docs.body.documents[0].attachments.map(a=>a.id),['good','wait']);
 console.log('PASS portal: a refused file is never listed, downloaded or attached');
})().catch(e=>{console.error(e);process.exit(1);});
