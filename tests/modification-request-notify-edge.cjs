// ci:fast
// «طلب تعديل» e-mail (edge function modification-request-notify): body check, the reviewer address (default swnw-reviewer@muse.ai, override
// only with one plain address), the e-mail has number / name / screen / branch / Cairo time and the FULL text (owner 2026-12-15) with long digit runs masked, and NO
// image or key; the sender's full name + job title in the subject and body (owner 2026-12-15), never masked; the flow: not allowed → 403 and nothing claimed; busy / sent → nothing sent; provider fails or throws → 'failed' recorded with the
// token (request stays saved); success → 'sent'; the provider secrets are read by NAME (MODIFICATION_MAIL_FROM over CONTRACTING_EMAIL_FROM).
'use strict';
(async()=>{
const assert=require('node:assert/strict'),fs=require('fs');
const C=await import('../supabase/functions/modification-request-notify/core.mjs');
const S=await import('../supabase/functions/service-report-notify/core.mjs');
const U='00000000-0000-4000-8000-000000000001';
assert.deepEqual(C.parseBody({id:U}),{id:U});
for(const bad of [null,{},{id:'1; drop'},'x',{id:U+'x'}])assert.throws(()=>C.parseBody(bad));
assert.equal(C.recipient(''),'swnw-reviewer@muse.ai');assert.equal(C.recipient('ops@swnw.test'),'ops@swnw.test');
for(const bad of ['a@b.com, evil@x.com','x <a@b.com>','no-at','a@b.com\nBcc: e@x.com'])assert.equal(C.recipient(bad),'swnw-reviewer@muse.ai',bad);
const claim={status:'ready',token:'tok-1',number:42,created_by_name:'مريم أحمد محمود 1234567',created_by_title:'موظفة استقبال',screen:'reception_services',screen_label:'خدمات العيادات الخارجية',branch_name:'سونو — حدائق الأهرام',
 created_at:'2026-12-15T10:05:00Z',text:'زرار الحفظ مش شغال والتليفون 01012345678\nسطر تاني <script> رقم 12345 '+'ب'.repeat(1900)+' آخر كلمة',has_image:true};
const m=C.buildEmail(claim);
assert.equal(m.subject,'طلب تعديل #42 من مريم أحمد محمود 1234567 — خدمات العيادات الخارجية','the sender\'s full name in the subject');
for(const s of [m.text,m.html]){assert.match(s,/#42/);assert.match(s,/مريم أحمد محمود 1234567 — موظفة استقبال/,'full name (never masked) + job title');assert.match(s,/سونو — حدائق الأهرام/);assert.match(s,/15\/12\/2026, 12:05 \(Cairo\)/);assert.doesNotMatch(s,/01012345678/);assert.doesNotMatch(s,/[٠-٩]/);}
assert.match(m.text,/مش في الإيميل/);assert.match(m.text,/نص الطلب:\nزرار الحفظ مش شغال والتليفون ••••••\nسطر تاني <script> رقم 12345 ب+ آخر كلمة\n/,'full text, line breaks kept');
assert.match(m.html,/آخر كلمة<\/div>/);assert.match(m.html,/white-space:pre-wrap/);assert.ok(!m.html.includes('<script>'),'escaped');assert.ok(m.html.includes('&lt;script&gt;'));
assert.ok(!/storage|image_path|\.png|\.jpg/.test(m.text+m.html),'no image link');
const m2=C.buildEmail({number:7,created_by_name:'',screen:'home',screen_label:'',branch_name:'',created_at:'2026-12-15T10:05:00Z',text:'x',has_image:false});
assert.equal(m2.subject,'طلب تعديل #7 — home');assert.match(m2.text,/اللي طلب: —\n/);assert.match(m2.text,/الفرع: —/);assert.match(m2.text,/فيه صورة؟: لأ/);
// provider secrets by NAME
const env=C.mailEnv(n=>({MODIFICATION_MAIL_FROM:'Swnw <m@x.test>',CONTRACTING_EMAIL_FROM:'c@x.test',RESEND_API_KEY:'rk'})[n]);
assert.equal(env.from,'Swnw <m@x.test>');assert.equal(env.resend,'rk');assert.equal(S.pickProvider(env).name,'resend');
assert.equal(C.mailEnv(n=>({CONTRACTING_EMAIL_FROM:'c@x.test'})[n]).from,'c@x.test');
assert.equal(S.pickProvider(C.mailEnv(()=>undefined)).error,'EMAIL_FROM_NOT_CONFIGURED');
// Resend wins over the Gmail settings the HR invitations use; MODIFICATION_MAIL_PROVIDER overrides; missing from → no Resend
const G={GMAIL_CLIENT_ID:'gid',GMAIL_CLIENT_SECRET:'gs',GMAIL_REFRESH_TOKEN:'gr',GMAIL_FROM:'hr@x.test'};
const both=Object.assign({},G,{RESEND_API_KEY:'rk',CONTRACTING_EMAIL_FROM:'Swnw <c@x.test>'});
assert.equal(S.pickProvider(C.mailEnv(n=>both[n])).name,'resend','Resend preferred over Gmail');
assert.equal(S.pickProvider(C.mailEnv(n=>Object.assign({MODIFICATION_MAIL_PROVIDER:'gmail'},both)[n])).name,'gmail','override → gmail');
assert.equal(S.pickProvider(C.mailEnv(n=>Object.assign({RESEND_API_KEY:'rk'},G)[n])).name,'gmail','no sender for Resend → Gmail still works');
assert.equal(S.pickProvider(C.mailEnv(n=>Object.assign({MODIFICATION_MAIL_PROVIDER:'resend',RESEND_API_KEY:'rk'},G)[n])).error,'EMAIL_FROM_NOT_CONFIGURED','forced Resend without a sender → clear error, no Gmail');
assert.equal(S.pickProvider(C.mailEnv(n=>G[n])).name,'gmail','only Gmail → Gmail');
// the flow
const run=async o=>{const log=[];const deps={allowed:async id=>{log.push(['allowed',id]);return o.allowed!==false;},claim:async id=>{log.push(['claim',id]);return o.claim===undefined?claim:o.claim;},
 send:async(to,msg)=>{log.push(['send',to,msg.subject]);if(o.throw)throw new Error('boom');return o.sent||{ok:true,provider:'resend'};},
 result:async(id,t,ok,code)=>{log.push(['result',id,t,ok,code]);},to:o.to};const r=await C.notify(U,deps);return {r,log};};
let x=await run({allowed:false});assert.equal(x.r.http,403);assert.deepEqual(x.log.map(l=>l[0]),['allowed'],'nothing claimed');
x=await run({claim:{status:'busy'}});assert.deepEqual(x.r.body,{status:'busy'});assert.deepEqual(x.log.map(l=>l[0]),['allowed','claim']);
x=await run({claim:{status:'already_sent'}});assert.deepEqual(x.r.body,{status:'already_sent'});
x=await run({});assert.deepEqual(x.r.body,{status:'sent',number:42});assert.deepEqual(x.log[2],['send','swnw-reviewer@muse.ai','طلب تعديل #42 من مريم أحمد محمود 1234567 — خدمات العيادات الخارجية']);
assert.deepEqual(x.log[3],['result',U,'tok-1',true,null]);
x=await run({to:'ops@swnw.test'});assert.equal(x.log[2][1],'ops@swnw.test');
x=await run({sent:{ok:false,code:'EMAIL_NOT_CONFIGURED'}});assert.deepEqual(x.r.body,{status:'failed',code:'EMAIL_NOT_CONFIGURED',number:42});assert.deepEqual(x.log[3],['result',U,'tok-1',false,'EMAIL_NOT_CONFIGURED']);
x=await run({throw:true});assert.equal(x.r.body.code,'EMAIL_SEND_FAILED');assert.equal(x.log[3][3],false);
// real provider helper with a fake fetch: the key goes only in the header, never in the reply
const calls=[];const r=await S.sendEmail(C.mailEnv(n=>({CONTRACTING_EMAIL_FROM:'Swnw <a@b.com>',RESEND_API_KEY:'secret-rk'})[n]),C.recipient(''),m,async(u,o)=>{calls.push([u,o]);return {ok:true};});
assert.deepEqual(r,{ok:true,provider:'resend'});assert.equal(JSON.parse(calls[0][1].body).to[0],'swnw-reviewer@muse.ai');assert.ok(!JSON.stringify(r).includes('secret-rk'));
// index.ts: caller JWT for the check, service role only for claim/result, imports the shared provider helper, no secret value in the file
const src=fs.readFileSync('supabase/functions/modification-request-notify/index.ts','utf8');
assert.match(src,/user\.rpc\("modification_request_notify_allowed"/);assert.match(src,/svc\.rpc\("modification_request_mail_claim"/);assert.match(src,/svc\.rpc\("modification_request_mail_result"/);
assert.match(src,/from "\.\.\/service-report-notify\/core\.mjs"/);assert.doesNotMatch(src,/console\.(log|error)/);assert.doesNotMatch(src,/re_[A-Za-z0-9]{10,}|SG\.[A-Za-z0-9]/);
assert.match(fs.readFileSync('supabase/config.toml','utf8'),/\[functions\.modification-request-notify\]\nverify_jwt = true|\[functions\.modification-request-notify\][\s\S]*?verify_jwt = true/);
console.log('PASS modification-request-notify: body, reviewer address, full text in the e-mail (digit runs masked, no image), secrets by name, allowed → claim → send → result, failed stays re-sendable');
})().catch(e=>{console.error(e);process.exit(1);});
