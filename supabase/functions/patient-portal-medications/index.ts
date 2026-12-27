import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
const URL=Deno.env.get("SUPABASE_URL")!,SERVICE=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,ANON=Deno.env.get("SUPABASE_ANON_KEY")!;
// --- portal visibility (keep identical in every patient-portal function; checked by test/portal-visibility.cjs) ---
// A record reaches the patient portal 24h after it was created, unless a doctor/staff member
// approved it earlier ("approved") or hid it ("hidden"). Fails closed if the lookup fails.
const PORTAL_VISIBILITY_DELAY_MS = 24 * 60 * 60 * 1000;
// deno-lint-ignore no-explicit-any
async function loadPortalVisibility(admin: any, patientIds: string[]): Promise<Map<string, string>> {
  const map = new Map<string, string>();
  if (!patientIds.length) return map;
  const { data, error } = await admin.from("patient_portal_visibility")
    .select("entity_type, entity_id, portal_status").in("patient_id", patientIds);
  if (error) throw new Error("PORTAL_VISIBILITY_UNAVAILABLE");
  for (const r of data || []) map.set(r.entity_type + ":" + r.entity_id, r.portal_status);
  return map;
}
function isPortalVisible(map: Map<string, string>, entityType: string, entityId: string, createdAt: unknown, now = Date.now()): boolean {
  const status = map.get(entityType + ":" + entityId);
  if (status === "approved") return true;
  if (status === "hidden" || status === "internal") return false;
  const t = new Date(String(createdAt || "")).getTime();
  return Number.isFinite(t) && t > 0 && now - t >= PORTAL_VISIBILITY_DELAY_MS;
}
// --- end portal visibility ---

const CORS={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(x:any,s=200)=>new Response(JSON.stringify(x),{status:s,headers:{...CORS,"Content-Type":"application/json; charset=utf-8","Cache-Control":"private, no-store"}});
const day=()=>new Intl.DateTimeFormat("en-CA",{timeZone:"Africa/Cairo",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());
function stamp(d:string,t:string){const[a,b,c]=d.split("-").map(Number),[h,m]=t.slice(0,5).split(":").map(Number);return Date.UTC(a,b-1,c,h,m)}
// A visit medicine that the doctor changed or stopped keeps its past doses only (patient_visit_medications.dose_from / dose_until, migration 20261222300000).
const inWindow=(m:any,k:string)=>(!m.dose_from||k>=String(m.dose_from).slice(0,16))&&(!m.dose_until||k<String(m.dose_until).slice(0,16));
function part(ms:number){const d=new Date(ms),date=d.getUTCFullYear()+"-"+String(d.getUTCMonth()+1).padStart(2,"0")+"-"+String(d.getUTCDate()).padStart(2,"0"),time=String(d.getUTCHours()).padStart(2,"0")+":"+String(d.getUTCMinutes()).padStart(2,"0");return{scheduled_key:date+"T"+time,scheduled_date:date,scheduled_time:time}}
function doses(m:any,d:string){const start=stamp(m.start_date,m.start_time||"08:00"),step=Number(m.frequency_hours)*3600000,end=start+Number(m.duration_days)*86400000,first=Math.max(0,Math.ceil((stamp(d,"00:00")-start)/step)),last=stamp(d,"23:59"),out=[];for(let i=first;;i++){const n=start+i*step;if(n>last||n>=end)break;const p=part(n);if(inWindow(m,p.scheduled_key))out.push(p)}return out}
// Whole-course doses (live drift brought into the repo 2026-11-15; used by op "summary").
function allDoses(m:any){const start=stamp(m.start_date,m.start_time||"08:00"),step=Number(m.frequency_hours)*3600000,end=start+Number(m.duration_days)*86400000,out=[];for(let i=0;;i++){const n=start+i*step;if(n>=end)break;const p=part(n);if(inWindow(m,p.scheduled_key))out.push(p)}return out}
// Ops "plan" and "record": the prescription's doses / exercises and the visit medicines together. Account, approved access, hidden records, future doses and the
// limit (end of the next day, Cairo) are all decided in the database (patient_portal_rx_plan / patient_portal_rx_record).
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const REFUSED:Record<string,number>={INVALID_DOSE:400,NO_APPROVED_MEDICAL_ACCESS:403,DOSE_NOT_AVAILABLE:400,DOSE_NOT_DUE:409,DOSE_CLOSED:409};
async function record(a:any,account:string,source:unknown,item:unknown,key:unknown,status:unknown){
  if(!["rx","visit"].includes(source as string)||!["taken","missed","clear"].includes(status as string)||typeof item!=="string"||!UUID.test(item)||typeof key!=="string"||key.length>20)return{error:"INVALID_DOSE",code:400};
  const r=await a.rpc("patient_portal_rx_record",{p_account:account,p_source:source,p_item:item,p_key:key,p_status:status});
  if(!r.error)return{data:r.data};
  const code=REFUSED[r.error.message];if(!code)throw new Error("RX_RECORD_FAILED");
  return{error:r.error.message as string,code};
}
async function ctx(req:Request,a:any){const h=req.headers.get("Authorization")||"";if(!h.toLowerCase().startsWith("bearer "))return null;const u=await createClient(URL,ANON,{global:{headers:{Authorization:h}}}).auth.getUser();if(!u.data.user)return null;const q=await a.from("patient_accounts").select("id,status,activation_completed_at").eq("auth_user_id",u.data.user.id).maybeSingle(),account=q.data;if(!account||account.status!=="active"||!account.activation_completed_at)return null;const x=await a.from("patient_account_access").select("patient_id,expires_at,revoked_at,verification_status").eq("account_id",account.id).eq("verification_status","approved");return{account,ids:Array.from(new Set((x.data||[]).filter((r:any)=>!r.revoked_at&&(!r.expires_at||new Date(r.expires_at)>new Date())).map((r:any)=>r.patient_id)))}}
Deno.serve(async req=>{if(req.method==="OPTIONS")return new Response(null,{headers:CORS});if(req.method!=="POST")return json({error:"METHOD_NOT_ALLOWED"},405);let b:any;try{b=await req.json()}catch{return json({error:"INVALID_JSON"},400)}const a=createClient(URL,SERVICE),c=await ctx(req,a);if(!c)return json({error:"PATIENT_ACCOUNT_NOT_ACTIVATED"},403);try{
if(b.op==="plan"){const r=await a.rpc("patient_portal_rx_plan",{p_account:c.account.id});if(r.error)throw new Error("RX_PLAN_FAILED");return json(r.data)}
if(b.op==="record"){const r=await record(a,c.account.id,b.source,b.item,b.key,b.status);return r.error?json({error:r.error},r.code):json(r.data)}
/* By design: dose schedules ignore the 24h rule (doses start the same day); only an explicitly hidden visit removes them. */const vis=await loadPortalVisibility(a,c.ids),v=await a.from("patient_visits").select("id,patient_id,doctor_name,specialty").in("patient_id",c.ids),by=new Map((v.data||[]).filter((x:any)=>{const st=vis.get("visit:"+x.id);return st!=="hidden"&&st!=="internal"}).map((x:any)=>[x.id,x])),ids=Array.from(by.keys()),today=day();if(!ids.length)return json({day:today,medications:[],summary:{total:0,taken:0,missed:0,last_taken_at:null}});if(b.op==="summary"){const q=await a.from("patient_visit_medications").select("*").in("visit_id",ids),meds=q.data||[],mi=meds.map((m:any)=>m.id),z=mi.length?await a.from("patient_medication_dose_completions").select("status,taken_at").in("medication_id",mi):{data:[]},rows=(z as any).data||[],taken=rows.filter((x:any)=>x.status==="taken"),missed=rows.filter((x:any)=>x.status==="missed");let total=0;meds.forEach((m:any)=>{total+=allDoses(m).length});const last=taken.reduce((mx:any,x:any)=>x.taken_at&&(!mx||x.taken_at>mx)?x.taken_at:mx,null);return json({total,taken:taken.length,missed:missed.length,last_taken_at:last})}if(b.op==="overview"){const q=await a.from("patient_visit_medications").select("*").in("visit_id",ids).eq("status","active"),meds=(q.data||[]).filter((m:any)=>doses(m,today).length),mi=meds.map((m:any)=>m.id),z=mi.length?await a.from("patient_medication_dose_completions").select("medication_id,scheduled_key,status,taken_at").in("medication_id",mi).eq("scheduled_date",today):{data:[]},state=new Map((z.data||[]).map((x:any)=>[x.medication_id+"|"+x.scheduled_key,x]));return json({day:today,medications:meds.map((m:any)=>({...m,visit:by.get(m.visit_id),doses:doses(m,today).map((d:any)=>({...d,completion:state.get(m.id+"|"+d.scheduled_key)||null}))}))})}if(b.op!=="set_dose"||typeof b.medication_id!=="string"||!["taken","missed"].includes(b.status))return json({error:"INVALID_DOSE"},400);const q=await a.from("patient_visit_medications").select("*").eq("id",b.medication_id).maybeSingle(),m=q.data;if(!m||!by.has(m.visit_id)||m.status!=="active")return json({error:"NO_APPROVED_MEDICAL_ACCESS"},403);const r=await record(a,c.account.id,"visit",m.id,b.scheduled_key,b.status);if(r.error)return json({error:r.error},r.code);const w=await a.from("patient_medication_dose_completions").select("medication_id,scheduled_key,status,taken_at,updated_at").eq("medication_id",m.id).eq("scheduled_key",b.scheduled_key).single();if(w.error)throw w.error;return json({ok:true,completion:w.data,day:today})}catch(e){console.error(e);return json({error:"MEDICATION_REQUEST_FAILED"},500)}});