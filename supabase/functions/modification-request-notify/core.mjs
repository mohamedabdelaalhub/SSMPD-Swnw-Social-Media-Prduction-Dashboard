// Pure helpers for modification-request-notify (testable in node; imported by index.ts). The e-mail itself goes through the SAME
// provider helper as service-report-notify (Gmail OAuth / Resend / Brevo / SendGrid — whichever secrets the server already has).
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const DEFAULT_TO="swnw-reviewer@muse.ai";
export const DASHBOARD_URL="https://mohamedabdelaalhub.github.io/SSMPD-Swnw-Social-Media-Prduction-Dashboard/";
const EMAIL=/^[^\s@<>"']+@[^\s@<>"']+\.[^\s@<>"']+$/;
export function parseBody(b){
  if(!b||typeof b!=="object")throw new Error("INVALID_BODY");
  if(!UUID.test(String(b.id||"")))throw new Error("INVALID_ID");
  return {id:String(b.id)};
}
// MODIFICATION_MAIL_TO (optional) overrides the reviewer address; anything that is not one plain address falls back to the default
export function recipient(v){const s=String(v||"").trim();return EMAIL.test(s)?s:DEFAULT_TO;}
const esc=(s)=>String(s==null?"":s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");
const oneLine=(s,n)=>String(s==null?"":s).replace(/[\r\n\t]+/g," ").replace(/\s+/g," ").trim().slice(0,n);
export function fmtTime(iso){
  try{return new Date(iso).toLocaleString("en-GB",{timeZone:"Africa/Cairo",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hour12:false})+" (Cairo)";}
  catch(_){return String(iso||"");}
}
// c = the claim row (number, created_by_name + created_by_title — the sender's full name, never masked (owner 2026-12-15), screen_label, screen, branch_name, created_at, text, has_image). The FULL request text
// (owner 2026-12-15; 2000 letters at most, line breaks kept) with long digit runs masked by the server — masked again here in case. No image.
export function buildEmail(c,dashboardUrl=DASHBOARD_URL){
  const num="#"+String(Number(c.number)||0);
  const mask=(s)=>String(s).replace(/[0-9]{6,}/g,"••••••").replace(/[٠-٩]{6,}/g,"••••••");
  const body=mask(String(c.text==null?"":c.text).replace(/\r\n?/g,"\n").trim().slice(0,2000));
  const name=oneLine(c.created_by_name,200)||"—",title=oneLine(c.created_by_title,120),who=title?name+" — "+title:name,screen=oneLine(c.screen_label||c.screen,120)||"—",branch=oneLine(c.branch_name,80)||"—",when=fmtTime(c.created_at);
  const subject="طلب تعديل "+num+(name!=="—"?" من "+name:"")+" — "+screen;
  const rows=[["رقم الطلب",num],["اللي طلب",who],["الشاشة",screen],["الفرع",branch],["الوقت",when],["فيه صورة؟",c.has_image?"أيوه (على الداشبورد بس، مش في الإيميل)":"لأ"]];
  const text=["طلب تعديل جديد من الداشبورد",""].concat(rows.map(r=>r[0]+": "+r[1]),["","نص الطلب:",body,"","الطلب والصورة على الداشبورد (المالك والإدارة): "+dashboardUrl,"ممنوع بيانات مرضى في الطلبات."]).join("\n");
  const html='<div dir="rtl" style="font-family:Tahoma,Arial,sans-serif;line-height:1.8"><p><b>طلب تعديل جديد من الداشبورد</b></p><table style="border-collapse:collapse">'+
    rows.map(r=>'<tr><td style="padding:2px 10px;color:#55657A">'+esc(r[0])+'</td><td style="padding:2px 10px">'+esc(r[1])+'</td></tr>').join("")+
    '</table><p><b>نص الطلب:</b></p><div style="white-space:pre-wrap;border:1px solid #E3E8F2;border-radius:8px;padding:8px 10px">'+esc(body)+'</div><p>الطلب والصورة على <a href="'+esc(dashboardUrl)+'">الداشبورد</a> (المالك والإدارة).</p><p style="color:#55657A;font-size:12px">ممنوع بيانات مرضى في الطلبات.</p></div>';
  return {subject,text,html};
}
// Provider (main chat 2026-12-15: the existing Resend account). The shared helper picks Gmail first whenever all four GMAIL_* are
// set (they are, for the HR invitations), so here Resend wins when RESEND_API_KEY + a sender are there; MODIFICATION_MAIL_PROVIDER
// ("gmail" | "resend", not a secret) overrides. Only the chosen provider's settings are handed to the helper.
export function mailEnv(get){
  const g=(n)=>String(get(n)||"").trim();
  const env={
    from:g("MODIFICATION_MAIL_FROM")||g("CONTRACTING_EMAIL_FROM"),
    resend:g("RESEND_API_KEY"),brevo:g("BREVO_API_KEY"),sendgrid:g("SENDGRID_API_KEY"),
    gmail:{id:g("GMAIL_CLIENT_ID"),secret:g("GMAIL_CLIENT_SECRET"),refresh:g("GMAIL_REFRESH_TOKEN"),from:g("GMAIL_FROM")},
  };
  const want=g("MODIFICATION_MAIL_PROVIDER").toLowerCase();
  const noGmail={id:"",secret:"",refresh:"",from:""};
  if(want==="gmail")return {from:"",resend:"",brevo:"",sendgrid:"",gmail:env.gmail};
  if(want==="resend")return {from:env.from,resend:env.resend,brevo:"",sendgrid:"",gmail:noGmail};
  if(env.resend&&env.from)env.gmail=noGmail;
  return env;
}
// The whole flow with injected deps (tested in node): allowed? (caller JWT) → claim (service) → send → result (service).
export async function notify(id,deps){
  const ok=await deps.allowed(id);
  if(!ok)return {http:403,body:{error:"NOT_ALLOWED_OR_NOT_FOUND"}};
  const c=await deps.claim(id);
  if(!c||c.status!=="ready")return {http:200,body:{status:c&&c.status||"missing"}};
  let sent;
  try{sent=await deps.send(recipient(deps.to),buildEmail(c,deps.dashboardUrl||DASHBOARD_URL));}catch(_){sent={ok:false,code:"EMAIL_SEND_FAILED"};}
  const code=sent&&sent.ok?null:String(sent&&sent.code||"EMAIL_SEND_FAILED").slice(0,60);
  await deps.result(id,c.token,!!(sent&&sent.ok),code);
  return {http:200,body:sent&&sent.ok?{status:"sent",number:c.number}:{status:"failed",code,number:c.number}};
}
