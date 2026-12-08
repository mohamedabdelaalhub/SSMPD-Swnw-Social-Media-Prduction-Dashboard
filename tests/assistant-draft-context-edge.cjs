// ci:fast
// «المفروض انه بيفهم يعني» (owner report 2026-12-08): a follow-up typed while a request is open stays that request. logic.ts: withDraft
// (unknown + the page's draft kind → that kind; nothing open → unchanged; a bad kind → unchanged); the schema reads «شامل»
// (vezeeta_inclusive); the prompt says « — » is a follow-up and a name at its start is the staff, not the patient; «فيزيتا شامل»
// → source فيزيتا + the booking carries the screen's discount (vezeeta, 40%) + need_sms (the page asks the SMS; never the model).
// index.ts applies withDraft with body.draft_intent.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const out=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp,Set});const L=m.exports;
const idx=fs.readFileSync('supabase/functions/reception-assistant/index.ts','utf8');
assert(/r\.data = withDraft\(r\.data, body\.draft_intent\)/.test(idx),'index.ts keeps an open request');
const U={intent:'unknown',patient_name:null};
assert.equal(L.withDraft(U,'book').intent,'book');assert.equal(L.withDraft(U,'refund').intent,'refund');
assert.equal(L.withDraft(U,undefined).intent,'unknown','nothing open → unchanged');assert.equal(L.withDraft(U,'drop_table').intent,'unknown','a bad kind → unchanged');
assert.equal(L.withDraft({intent:'cancel'},'book').intent,'cancel','a request the model placed stays as read');
assert(L.EXTRACT_SCHEMA.required.includes('vezeeta_inclusive')&&L.EXTRACT_SCHEMA.properties.vezeeta_inclusive,'the schema reads «شامل»');
assert(/« — »/.test(L.SYSTEM)&&/تكملة لنفس الطلب/.test(L.SYSTEM),'the prompt: « — » = a follow-up of the same request');
assert(/اسم الموظف/.test(L.SYSTEM)&&/ماتحطهوش اسم المريض/.test(L.SYSTEM),'the prompt: a name at the start of the follow-up is the staff');
assert(/vezeeta_inclusive = true/.test(L.SYSTEM),'the prompt: «فيزيتا شامل»');
// «شامل» with Vezeeta in a booking (the source word missing but «فيزيتا شامل» said → فيزيتا)
const now=new Date(),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(now.getTime()+86400000));
const at=t=>new Date(day+'T'+t+':00+02:00').toISOString();
const snap={patients:[{id:'p1',name:'مريض تجربة',file_no:'P-1',phone:'01000000001'}],providers:[{id:'d1',name:'د. أحمد سمير',department:'x'}],services:[{id:'s1',name:'كشف',price:500,minutes:15,department:'x',active:true}],
 availability:[{provider_id:'d1',starts_at:at('09:00'),ends_at:at('21:00')}],appointments:[],invoices:[]};
const ex=o=>({intent:'book',patient_name:null,patient_phone:null,patient_file:'P-1',doctor:'أحمد سمير',department:null,service:'كشف',day,time:'10:00',source:null,payment_method:null,amount_said:null,vezeeta_inclusive:null,...o});
const lb=p=>Object.fromEntries(p.bullets.map(b=>[b.label,b.value]));
let p=L.propose(ex({source:'فيزيتا',vezeeta_inclusive:true}),snap,{},'me',now,{book:true});
assert.equal(lb(p)['المصدر'],'فيزيتا');assert.equal(lb(p)['الخصم'],'فيزيتا شامل \u206640%\u2069 — برسالة فيزيتا (SMS)');
assert(!p.warnings.some(w=>/تعديل الحجز|ما بيتسجّلش/.test(w)),'no manual steps (owner: «خليه يعمله»)');
assert.equal(p.payload.booking.source,'vezeeta');assert.equal(p.payload.booking.discount_kind,'vezeeta');assert.equal(p.payload.booking.discount_percent,40,'the screen\'s «فيزيتا شامل» 40%');assert.equal(p.need_sms,true,'the page asks the SMS before «نفّذ»');assert(!('discount_proof_text' in p.payload.booking),'the SMS is added by the page, never by the model');
p=L.propose(ex({source:null,vezeeta_inclusive:true}),snap,{},'me',now,{book:true});assert.equal(p.payload&&p.payload.booking.source,'vezeeta','«شامل» with Vezeeta and no source word → فيزيتا');
p=L.propose(ex({source:'فيسبوك',vezeeta_inclusive:null}),snap,{},'me',now,{book:true});assert(!lb(p)['الخصم'],'no «شامل» → no discount line');assert(!p.need_sms&&!('discount_kind' in p.payload.booking),'no «شامل» → no discount');
console.log('PASS assistant draft context (logic.ts): withDraft keeps an open request (unknown → its kind; nothing open / a bad kind → unchanged); «شامل» read; the prompt rules (« — » follow-up, the staff\'s name ignored, فيزيتا شامل); «فيزيتا شامل» → source فيزيتا + the discount line + where it is recorded, nothing applied.');
