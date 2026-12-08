// ci:fast
// «✦ مساعد الاستقبال» — cancel / reschedule in logic.ts (owner 2026-12-08). The proposal comes ONLY from the snapshot: the patient's
// upcoming «booked» bookings; the one meant by day/time, else a pick list («ده» sends appointment_id, never the model); cancel needs a
// reason; reschedule: before → after, the new slot checked against the others (its own slot does not block it), nearest free times when
// taken, doctor / service changed only when said; «الاعتماد» line; payloads for hold_cancel / hold_reschedule; no rights → no proposal.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const out=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp});const L=m.exports;
const idx=fs.readFileSync('supabase/functions/reception-assistant/index.ts','utf8');
assert(/pick\.appointment_id/.test(idx)&&/appointment_id: pickId/.test(idx),'the picked booking comes from the click, not the model');
assert(L.EXTRACT_SCHEMA.properties.intent.enum.includes('cancel')&&L.EXTRACT_SCHEMA.properties.intent.enum.includes('reschedule'));
const now=new Date('2026-12-07T08:00:00Z'),T='2026-12-08',at=(d,h)=>L.cairoISO(d,h);Date.now=()=>now.getTime();
const P=(...a)=>JSON.parse(JSON.stringify(L.propose(...a)));
const snap={patients:[{id:'p1',name:'منى تجربة',file_no:'DEMO-001',phone:'01000000042'}],
 providers:[{id:'d1',name:'د. أحمد مثال',department:'جلدية',active:true},{id:'d2',name:'د. سامي تجربة',department:'جلدية',active:true}],
 services:[{id:'s1',name:'كشف جلدية',department:'جلدية',price:300,minutes:30,active:true}],
 availability:[{provider_id:'d1',starts_at:at(T,'10:00'),ends_at:at(T,'18:00')},{provider_id:'d2',starts_at:at(T,'10:00'),ends_at:at(T,'18:00')}],
 appointments:[{id:'a1',provider_id:'d1',service_id:'s1',patient_id:'p1',status:'booked',starts_at:at(T,'13:00'),ends_at:at(T,'13:30')},
  {id:'a2',provider_id:'d1',service_id:'s1',patient_id:'p1',status:'booked',starts_at:at('2026-12-09','11:00'),ends_at:at('2026-12-09','11:30')},
  {id:'a3',provider_id:'d1',service_id:'s1',patient_id:'px',status:'booked',starts_at:at(T,'15:00'),ends_at:at(T,'15:30')},
  {id:'a4',provider_id:'d1',service_id:'s1',patient_id:'p1',status:'cancelled',starts_at:at(T,'16:00'),ends_at:at(T,'16:30')}],
 invoices:[],shifts:[]};
const ex=o=>({intent:'cancel',patient_name:'منى تجربة',patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,...o});
const lb=p=>Object.fromEntries(p.bullets.map(b=>[b.label,b.value]));
// cancel: two bookings, none named → pick list (booked only, by date)
let p=P(ex({reason:'اعتذرت'}),snap,{},'me',now);
assert.equal(p.ready,false);assert.deepEqual(p.bookings.map(b=>b.id),['a1','a2']);assert.match(p.bookings[0].label,/كشف جلدية — د\. أحمد مثال — /);
// picked → ready with the reason
p=P(ex({reason:'اعتذرت',appointment_id:'a2'}),snap,{},'me',now);
assert.equal(p.ready,true);assert.equal(p.action,'hold_cancel');assert.deepEqual(p.payload,{appointment_id:'a2',reason:'اعتذرت'});
assert.equal(lb(p)['السبب'],'اعتذرت');assert.match(lb(p)['الاعتماد'],/مش محتاج/);
// day named → that booking; no reason → asked
p=P(ex({day:'بكرة'}),snap,{},'me',now);assert.equal(p.ready,false);assert.equal(lb(p)['السبب'],'اكتب سبب الإلغاء');assert.match(lb(p)['الحجز'],/كشف جلدية/);
// reschedule: old day → new time same day, free (its own slot does not block)
const rx=o=>ex({intent:'reschedule',...o});
p=P(rx({old_day:'بكرة',time:'13:15'}),snap,{},'me',now);
assert.equal(p.ready,true,JSON.stringify(p));assert.equal(p.action,'hold_reschedule');
assert.deepEqual(p.payload,{appointment_id:'a1',booking:{starts_at:at(T,'13:15'),provider_id:null,service_id:null}});
assert.match(lb(p)['قبل'],/1:00/);assert.match(lb(p)['بعد'],/1:15 .*\(فاضي ✓\)/);
// taken → not ready + nearest free
p=P(rx({old_day:'بكرة',time:'15:00'}),snap,{},'me',now);
assert.equal(p.ready,false);assert(p.warnings.some(w=>/محجوز — أقرب ميعاد فاضي/.test(w)));assert(p.alternatives.length>=1);
// another doctor when said
p=P(rx({old_day:'بكرة',doctor:'سامي',time:'15:00'}),snap,{},'me',now);
assert.equal(p.ready,true);assert.equal(p.payload.booking.provider_id,'d2');assert.match(lb(p)['بعد'],/د\. سامي تجربة/);
// no new time → asked
p=P(rx({old_day:'بكرة'}),snap,{},'me',now);assert.equal(p.ready,false);assert.match(lb(p)['بعد'],/الميعاد الجديد إمتى؟/);
// no upcoming booking / no rights
p=P(ex({patient_name:'منى تجربة',reason:'x y'}),{...snap,appointments:[]},{},'me',now);assert.match(p.reply,/مفيش حجز جاي/);
p=P(ex({reason:'اعتذرت'}),snap,{},'me',now,{book:false,collect:false,cancel:false,reschedule:false});assert.match(p.reply,/مالوش صلاحية تعديل الحجوزات/);assert.equal(p.action,null);
console.log('PASS assistant cancel / reschedule logic: pick list of booked bookings, picked id from the click, reason required, reschedule before → after with its own slot not blocking, taken → nearest free, another doctor when said, missing new time asked, no booking / no rights.');
