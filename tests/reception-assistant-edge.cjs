// ci:fast
// reception-assistant edge function («✦ مساعد الاستقبال», owner 2026-12-07): both files parse; index.ts writes nothing, reads the
// snapshot AS THE USER, takes the usage cap before the model, model = claude-sonnet-5-5; logic.ts (run here) keeps phones / file numbers
// away from the model, and builds the proposal ONLY from the snapshot: one patient or the same-name list (code + masked phone), doctor,
// service + price from the list (consult assumed when not said), free slot check + nearest free times, «مصدر الحجز» required,
// warnings (old open invoice, supplies-included service, doctor not there), collection amount from the invoice (said ≠ due warned,
// more than due never proposed), no open shift warned; payload shaped for public.clinic_reception_assistant hold_book / hold_collect.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const dir='supabase/functions/reception-assistant/';
for(const f of ['index.ts','logic.ts']){const src=fs.readFileSync(dir+f,'utf8');const ast=ts.createSourceFile(f,src,ts.ScriptTarget.ES2022,true,ts.ScriptKind.TS);assert.equal(ast.parseDiagnostics.length,0,f+' parses');}
const idx=fs.readFileSync(dir+'index.ts','utf8');
assert(!/\.from\(|\.insert\(|\.update\(|\.delete\(|hold_|confirm/.test(idx),'index.ts writes nothing and never holds');assert(/p_action: "can"/.test(idx),'asks what the member may do');
assert(/user\.rpc\("clinic_reception_snapshot"/.test(idx),'snapshot as the user');
assert(idx.indexOf('clinic_reception_assistant_usage_take')>0&&idx.indexOf('clinic_reception_assistant_usage_take')<idx.indexOf('llmJson<'),'its own cap before the model');assert(/service\.rpc\("clinic_reception_assistant_usage_record"/.test(idx)&&!/staff_assistant_usage/.test(idx),'its own budget, not «اسأل المساعد»');
assert(/claudeModel: "claude-sonnet-5-5"/.test(idx),'Sonnet');assert(/redactMessage\(message\)/.test(idx)&&/input: text/.test(idx),'only the redacted text goes to the model');
const out=ts.transpileModule(fs.readFileSync(dir+'logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp});const L=m.exports;

// redaction
const rd=L.redactMessage('احجز لمنى تجربة ٠١٠٠٠٠٠٠٠٤٢ ملف P-2026-001042 بكرة 5');
assert(!/0100|001042/.test(rd.text),'phone + file number never reach the model');assert.equal(rd.map['[PHONE_1]'].replace(/\D/g,''),'01000000042');assert.equal(rd.map['[FILE_1]'],'P-2026-001042');
assert.equal(L.fold('د. أحمد مثال'),'احمد مثال');assert.equal(L.maskPhone('01000000042'),'0100****042');

// a fixed «now»: Monday 2026-12-07 10:00 Cairo
const now=new Date('2026-12-07T08:00:00Z'),tomorrow='2026-12-08';
assert.equal(L.resolveDay('بكرة',now),tomorrow);assert.equal(L.resolveDay('النهارده',now),'2026-12-07');assert.equal(L.resolveDay('الخميس',now),'2026-12-10');
assert.equal(L.cairoISO(tomorrow,'17:00'),'2026-12-08T15:00:00.000Z');
const P=(...a)=>JSON.parse(JSON.stringify(L.propose(...a)));const realNow=Date.now;Date.now=()=>now.getTime();
const at=(d,h)=>L.cairoISO(d,h);
const snap={
 patients:[{id:'p1',name:'منى تجربة',file_no:'P-2026-001042',phone:'01000000042'},{id:'p2',name:'سارة مثال',file_no:'P-2026-000311',phone:'01011111021'},{id:'p3',name:'سارة مثال',file_no:'P-2026-000958',phone:'01122222740'}],
 providers:[{id:'d1',name:'د. أحمد مثال',department:'جلدية',active:true},{id:'d2',name:'د. ليلى تجربة',department:'أسنان',active:true}],
 services:[{id:'s1',name:'كشف جلدية',department:'جلدية',price:300,minutes:30,active:true},{id:'s2',name:'جلسة ليزر',department:'جلدية',price:900,minutes:30,active:true,supplies_included:true},{id:'s3',name:'كشف أسنان',department:'أسنان',price:250,minutes:30,active:true}],
 availability:[{provider_id:'d1',starts_at:at(tomorrow,'12:00'),ends_at:at(tomorrow,'16:00')},{provider_id:'d1',starts_at:at('2026-12-09','16:00'),ends_at:at('2026-12-09','20:00')}],
 appointments:[{provider_id:'d1',patient_id:'p2',status:'booked',starts_at:at(tomorrow,'12:00'),ends_at:at(tomorrow,'12:30')}],
 invoices:[{id:'i1',patient_id:'p1',due:'500',description:'كشف جلدية + صبغة',created_at:'2026-12-01'}],
 shifts:[{id:'sh1',cashier_id:'me',status:'open'}]};
const ex=o=>({intent:'book',patient_name:null,patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,...o});

// booking — everything clear
let p=P(ex({patient_name:'منى تجربة',doctor:'د. أحمد مثال',service:'كشف جلدية',day:'بكرة',time:'13:00',source:'فيسبوك'}),snap,{},'me',now);
assert.equal(p.ready,true,JSON.stringify(p));assert.equal(p.action,'hold_book');
assert.deepEqual(p.payload,{booking:{patient_id:'p1',provider_id:'d1',service_id:'s1',starts_at:at(tomorrow,'13:00'),source:'facebook',source_evidence:'patient'}});
const lbl=Object.fromEntries(p.bullets.map(b=>[b.label,b]));
assert.match(lbl['المريض'].value,/منى تجربة — P-2026-001042 — \u2066?0100\*\*\*\*042/);assert.match(lbl['الخدمة'].value,/كشف جلدية — 300 ج\.م/);assert.match(lbl['الميعاد'].value,/فاضي ✓/);
assert.equal(lbl['الدفع'].assumed,true,'payment not said → (افتراضي — اتأكد)');assert.equal(lbl['المصدر'].value,'فيسبوك');
assert(p.warnings.some(w=>/فاتورة قديمة مفتوحة بـ500 ج\.م/.test(w)),'old open invoice warned');
// phone placeholder restored server-side
p=P(ex({patient_phone:'[PHONE_1]',doctor:'أحمد',day:'بكرة',time:'13:00',source:'تليفون'}),snap,{'[PHONE_1]':'+20 100 000 0042'},'me',now);
assert.equal(p.payload.booking.patient_id,'p1');assert.equal(p.payload.booking.service_id,'s1','consult assumed when not said');assert.equal(p.bullets.find(b=>b.label==='الخدمة').assumed,true);
// same name → list by code, nothing guessed
p=P(ex({patient_name:'سارة مثال',doctor:'أحمد',day:'بكرة',time:'13:00',source:'فيسبوك'}),snap,{},'me',now);
assert.equal(p.ready,false);assert.equal(p.candidates.length,2);assert.deepEqual(p.candidates.map(c=>c.file_no),['P-2026-000311','P-2026-000958']);assert.equal(p.candidates[0].phone,'0101****021');assert.equal(p.payload,null);
// slot taken / doctor not there → not ready + nearest free times
p=P(ex({patient_name:'منى تجربة',doctor:'أحمد',day:'بكرة',time:'12:00',source:'فيسبوك'}),snap,{},'me',now);
assert.equal(p.ready,false);assert(p.warnings.some(w=>/محجوز — أقرب ميعاد فاضي/.test(w)));assert(p.alternatives.length>=1&&p.alternatives[0].starts_at===at(tomorrow,'12:30'));
p=P(ex({patient_name:'منى تجربة',doctor:'أحمد',day:'بكرة',time:'17:00',source:'فيسبوك'}),snap,{},'me',now);
assert(p.warnings.some(w=>/مش موجود في الميعاد ده/.test(w)));assert.equal(p.ready,false);
// «مصدر الحجز» required; supplies-included service warned
p=P(ex({patient_name:'منى تجربة',doctor:'أحمد',service:'ليزر',day:'بكرة',time:'13:00'}),snap,{},'me',now);
assert.equal(p.ready,false);assert(p.missing.includes('source'));assert(p.warnings.some(w=>/شاملة المستلزمات/.test(w)));
// unknown doctor / unknown patient / not a booking
p=P(ex({patient_name:'منى تجربة',doctor:'د. مش موجود',day:'بكرة',time:'13:00',source:'فيسبوك'}),snap,{},'me',now);assert(p.missing.includes('doctor'));assert.equal(p.ready,false);
p=P(ex({patient_name:'حد مش موجود'}),snap,{},'me',now);assert.match(p.bullets[0].value,/مالقيتش ملف باسم «حد مش موجود» — اكتب رقم موبايل المريض/);assert(p.missing.includes('phone'),'a new file: one question, the mobile (owner 2026-12-08)');
p=P(ex({intent:'unknown'}),snap,{},'me',now);assert.match(p.reply,/حجز ميعاد، تحصيل فلوس، إلغاء حجز، تغيير ميعاد، بلاغ غلطة، إلغاء خدمة، أو تسجيل فلوس رجعت لمريض/);

// collection — amount from the invoice, said ≠ due warned, never more than due
p=P(ex({intent:'collect',patient_name:'منى تجربة',amount_said:450,payment_method:'كاش'}),snap,{},'me',now);
assert.equal(p.ready,true);assert.equal(p.action,'hold_collect');assert.deepEqual(p.payload,{invoice_id:'i1',amount:'450',method:'cash',shift_id:'sh1'});
assert(p.warnings.some(w=>/الفاتورة بـ500 ج\.م — هتحصّل 450 ج\.م بس/.test(w)));
p=P(ex({intent:'collect',patient_name:'منى تجربة',amount_said:600}),snap,{},'me',now);
assert.equal(p.payload.amount,'500','more than the due is never proposed');assert(p.warnings.some(w=>/الفاتورة بـ500 ج\.م مش 600 ج\.م/.test(w)));
assert.equal(p.bullets.find(b=>b.label==='الطريقة').assumed,true);
p=P(ex({intent:'collect',patient_name:'منى تجربة'}),snap,{},'someone-else',now);assert(p.warnings.some(w=>/مفيش وردية مفتوحة باسمك/.test(w)));
p=P(ex({intent:'collect',patient_name:'سارة مثال'}),snap,{},'me',now);assert.equal(p.candidates.length,2);
p=P(ex({intent:'collect',patient_phone:'01122222740'}),snap,{},'me',now);assert.match(p.reply,/مفيش فاتورة مفتوحة/);
// a member without collect / book is told so, nothing proposed
p=P(ex({intent:'collect',patient_name:'منى تجربة'}),snap,{},'me',now,{book:true,collect:false});assert.equal(p.action,null);assert.match(p.reply,/مالوش صلاحية التحصيل/);
p=P(ex({patient_name:'منى تجربة'}),snap,{},'me',now,{book:false,collect:false});assert.match(p.reply,/مالوش صلاحية الحجز/);
Date.now=realNow;
console.log('PASS reception-assistant edge: parses; writes nothing, snapshot as the user, cap before the model, Sonnet, redacted text only; proposal from the snapshot (patient / same-name list, doctor, service + price, consult assumed, free slot + nearest, source required, old invoice / supplies / doctor-not-there warnings), collection from the invoice (said ≠ due warned, never more), no-shift warning, payloads for hold_book / hold_collect.');
