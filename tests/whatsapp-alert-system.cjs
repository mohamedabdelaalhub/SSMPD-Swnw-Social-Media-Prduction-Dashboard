// ci:fast
// whatsapp-alert + «تنبيه النظام» (mig 20261209200000). Stubbed edge run (esbuild, fake supabase client, fake Deno.serve):
//  - system_kind bridge_down / bridge_reminder / bridge_up (or the older reason = "bridge_down") → the red alert row as before
//    (category "system" accepted) AND public.system_alert_notify(kind, message) called once;
//  - an ordinary customer alert → no fan-out, response unchanged ({ok:true});
//  - a failing fan-out never fails the request; unknown system_kind → no fan-out; auth / phone checks unchanged.
const assert=require('node:assert/strict'),{execFileSync}=require('node:child_process'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'waa-')),out=path.join(dir,'waa.cjs'),stub=path.join(dir,'sb.cjs');
fs.writeFileSync(stub,"exports.createClient=(...a)=>globalThis.__client(...a);");
execFileSync('npx',['-y','esbuild','supabase/functions/whatsapp-alert/index.ts','--bundle','--platform=node','--external:npm:*','--external:jsr:*','--format=cjs','--log-level=error','--outfile='+out],{stdio:'inherit'});
const Module=require('node:module'),orig=Module._resolveFilename;
Module._resolveFilename=function(req,...rest){const s=String(req);if(s.startsWith('npm:'))return stub;if(s.startsWith('jsr:'))return stub;return orig.call(this,req,...rest);};
let handler=null;const env={WHATSAPP_ALERT_SECRET:'s3cret',SUPABASE_URL:'https://x.test',SUPABASE_SERVICE_ROLE_KEY:'k'};
globalThis.Deno={env:{get:k=>env[k]},serve:h=>{handler=h;}};
let rows=[],rpcs=[],rpcFail=false;
globalThis.__client=()=>({from:t=>({upsert:async(r)=>{rows.push([t,r]);return {error:null};}}),
 rpc:async(n,a)=>{rpcs.push([n,a]);if(rpcFail)throw new Error('down');return {data:{ok:true,sent:4},error:null};}});
const mod=require(out);
const post=(b,secret='s3cret')=>handler(new Request('https://x.test/',{method:'POST',headers:{'X-WhatsApp-Alert-Secret':secret,'Content-Type':'application/json'},body:JSON.stringify(b)}));
(async()=>{
 assert.equal(typeof handler,'function');
 assert.equal(mod.systemKindOf({system_kind:'bridge_up'}),'bridge_up');assert.equal(mod.systemKindOf({reason:'bridge_down'}),'bridge_down');
 assert.equal(mod.systemKindOf({system_kind:'nope'}),null);assert.equal(mod.systemKindOf({reason:'complaint'}),null);
 // 1) bridge down (new agent build)
 let r=await post({phone:'0233334444',category:'system',system_kind:'bridge_down',reason:'bridge_down',customer_message:'الربط مع ماسا واقع من 10 دقايق',event_id:'bridge:1'});
 assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true,system_kind:'bridge_down',notified:4});
 assert.equal(rows.length,1);assert.equal(rows[0][0],'social_messages');assert.equal(rows[0][1].category,'system');assert.equal(rows[0][1].alert,true);
 assert.deepEqual(rpcs,[['system_alert_notify',{p_kind:'bridge_down',p_message:'الربط مع ماسا واقع من 10 دقايق'}]]);
 // 2) older agent build: reason only, category handoff
 rows=[];rpcs=[];r=await post({phone:'0233334444',category:'handoff',reason:'bridge_down'});
 assert.deepEqual(await r.json(),{ok:true,system_kind:'bridge_down',notified:4});assert.equal(rows[0][1].category,'handoff');
 assert.deepEqual(rpcs,[['system_alert_notify',{p_kind:'bridge_down',p_message:null}]],'no text → the DB default');
 // 3) reminder / up
 for(const k of ['bridge_reminder','bridge_up']){rpcs=[];r=await post({phone:'0233334444',category:'system',system_kind:k,reason:'r '+k});assert.equal((await r.json()).system_kind,k);assert.deepEqual(rpcs,[['system_alert_notify',{p_kind:k,p_message:'r '+k}]]);}
 // 4) ordinary customer alert: unchanged
 rows=[];rpcs=[];r=await post({phone:'201001234567',category:'complaint',reason:'شكوى',customer_message:'x'});
 assert.deepEqual(await r.json(),{ok:true});assert.equal(rpcs.length,0);assert.equal(rows[0][1].category,'complaint');
 rows=[];r=await post({phone:'201001234567',category:'weird'});assert.equal(rows[0][1].category,'handoff','unknown category still → handoff');
 // 5) fan-out failure never fails the request
 rpcFail=true;rpcs=[];r=await post({phone:'0233334444',system_kind:'bridge_down'});assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true,system_kind:'bridge_down',notified:null});rpcFail=false;
 // 6) auth / phone unchanged
 assert.equal((await post({phone:'0233334444',system_kind:'bridge_down'},'bad')).status,401);
 rpcs=[];assert.equal((await post({phone:'12',system_kind:'bridge_down'})).status,400);assert.equal(rpcs.length,0);
 console.log('PASS whatsapp-alert system alerts: system_kind / reason bridge_down → red alert (category system) + system_alert_notify once; customer alerts unchanged; fan-out failure ignored; auth/phone checks unchanged.');
})().catch(e=>{console.error(e);process.exit(1);});
