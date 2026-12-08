// ci:fast
// «✦ مساعد الاستقبال» finds the patient (owner report 2026-12-08 17:19: «عايز اعمل حجز باسم محمد عبدالعال عند د. دينا حسني اليوم الساعة 11»
// → «مالقيتش ملف للمريض ده»). logic.ts: select-search folding with spaces ignored («عبد العال» = «عبدالعال», أ/إ/آ, ة, ى); «باسم X» = X;
// archive files (index.ts adds them from clinic_reception_patient_lookup) book by archive id; more than one → «اختر المريض» list;
// none → a NEW file: one question «رقم الموبايل», then a ready booking with new_patient (made on «نفّذ»), never «اعمله ملف الأول»;
// «اليوم الساعة 11» said at 17:19 → 23:00 when the doctor works then, else one line + the nearest free time.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const out=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp,Set});const L=m.exports;
const idx=fs.readFileSync('supabase/functions/reception-assistant/index.ts','utf8');
assert(/clinic_reception_patient_lookup/.test(idx),'index.ts searches the archive as the user');
assert(!/اعمله ملف الأول/.test(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8')),'never «اعمله ملف الأول»');
assert(/«حجز باسم X»/.test(L.SYSTEM),'the model is told «باسم» is not part of the name');
const now=new Date('2026-12-08T15:19:00Z'),D='2026-12-08',at=h=>L.cairoISO(D,h);Date.now=()=>now.getTime();   // 17:19 Cairo
const P=(...a)=>JSON.parse(JSON.stringify(L.propose(...a)));
const dina={id:'d1',name:'د. دينا حسني',department:'جلدية',active:true},svc={id:'s1',name:'كشف جلدية',department:'جلدية',price:400,minutes:30};
const base={providers:[dina],services:[svc],appointments:[],invoices:[],shifts:[],availability:[{provider_id:'d1',starts_at:at('09:00'),ends_at:at('23:59')}]};
const ex=o=>({intent:'book',patient_name:'محمد عبدالعال',patient_phone:null,patient_file:null,doctor:'دينا حسني',department:null,service:null,day:'اليوم',time:'11:00',source:'تليفون',payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,...o});
const lb=p=>Object.fromEntries(p.bullets.map(b=>[b.label,b.value]));
// 1) the workspace file is spelled «محمد عبد العال» — found (spaces ignored); 11 → 23:00 (the doctor works then)
let snap={...base,patients:[{id:'p1',name:'محمّد عبد العال',file_no:'P-2026-000101',phone:'01000000101'},{id:'p9',name:'أحمد سمير',file_no:'P-9',phone:'01000000909'}]};
let p=P(ex(),snap,{},'me',now);
assert.equal(p.ready,true,JSON.stringify(p));assert.equal(p.payload.booking.patient_id,'p1');assert.equal(p.payload.booking.starts_at,at('23:00'));
assert.match(lb(p)['الميعاد'],/11 الصبح عدّت — فهمتها 11 بالليل/);assert.equal(p.payload.new_patient,undefined);
// «باسم محمد عبدالعال» (the model kept «باسم») — still found
assert.equal(P(ex({patient_name:'باسم محمد عبدالعال'}),snap,{},'me',now).payload.booking.patient_id,'p1');
// أ/إ/آ, ة, ى folding
assert.equal(P(ex({patient_name:'احمد سمير'}),snap,{},'me',now).payload.booking.patient_id,'p9');
// 2) three files → «اختر المريض» list with the codes (archive files included, picked by code)
snap={...base,patients:[{id:'p1',name:'محمد عبد العال',file_no:'P-101',phone:'01000000101'},{id:null,archive_patient_id:'a2',name:'محمد عبدالعال',file_no:'P-102',phone:'01000000102'},{id:null,archive_patient_id:'a3',name:'محمد عبدالعال حسن',file_no:'P-103',phone:'01000000103'}]};
p=P(ex(),snap,{},'me',now);assert.equal(p.candidates.length,3);assert.match(p.reply,/اختر المريض/);assert.deepEqual(p.candidates.map(c=>c.file_no),['P-101','P-102','P-103']);
// picked an archive file → books by archive id (the server attaches it)
p=P(ex({patient_file:'P-102'}),snap,{},'me',now);assert.equal(p.ready,true);assert.deepEqual([p.payload.booking.patient_id,p.payload.booking.archive_patient_id],[null,'a2']);
// 2b) an archive file with NO phone → ONE question (the mobile) → the booking carries it (the reception's copy only)
snap={...base,patients:[{id:null,archive_patient_id:'a7',name:'محمد عبدالعال',file_no:'P-107',phone:null}]};
p=P(ex(),snap,{},'me',now);assert.equal(p.ready,false);assert.deepEqual(p.missing,['phone']);assert.match(lb(p)['المريض'],/P-107 — الملف مالوش تليفون: اكتب رقم موبايل المريض/);
p=P(ex({patient_phone:'01055544433'}),snap,{},'me',now);assert.equal(p.ready,true);assert.deepEqual([p.payload.booking.archive_patient_id,p.payload.booking.patient_phone],['a7','01055544433']);
assert.match(lb(p)['المريض'],/الموبايل \u20660105\*\*\*\*433\u2069 \(هيتسجّل في الاستقبال بس — ملف الأرشيف مش هيتعدّل\)/);
// 2c) a file already on the reception list whose phone is '' (live dry-run H1) → asked too; the booking carries it with its own id
snap={...base,patients:[{id:'p5',archive_patient_id:'a5',name:'محمد عبدالعال',file_no:'P-105',phone:''}]};
p=P(ex(),snap,{},'me',now);assert.equal(p.ready,false);assert.deepEqual(p.missing,['phone']);assert.match(lb(p)['المريض'],/P-105 — الملف مالوش تليفون: اكتب رقم موبايل المريض/);
p=P(ex({patient_phone:'01055544422'}),snap,{},'me',now);assert.equal(p.ready,true);assert.deepEqual([p.payload.booking.patient_id,p.payload.booking.archive_patient_id,p.payload.booking.patient_phone],['p5',undefined,'01055544422']);
snap={...base,patients:[{id:'p6',name:'محمد عبدالعال',file_no:'P-106',phone:'  '}]};
p=P(ex(),snap,{},'me',now);assert.deepEqual(p.missing,['phone']);
// a file WITH a phone never asks it, and sends none
snap={...base,patients:[{id:null,archive_patient_id:'a8',name:'محمد عبدالعال',file_no:'P-108',phone:'01000000108'}]};
p=P(ex(),snap,{},'me',now);assert.equal(p.ready,true);assert.equal(p.payload.booking.patient_phone,undefined);
// 3) no file at all → ONE question: the mobile; never «اعمله ملف الأول»
snap={...base,patients:[]};
p=P(ex(),snap,{},'me',now);assert.equal(p.ready,false);assert.deepEqual(p.missing,['phone']);assert.match(lb(p)['المريض'],/مالقيتش ملف باسم «محمد عبدالعال» — اكتب رقم موبايل المريض/);
assert(!/اعمله ملف/.test(JSON.stringify(p)));
p=P(ex({patient_phone:'01012345678'}),snap,{},'me',now);assert.equal(p.ready,true);assert.deepEqual(p.payload.new_patient,{full_name:'محمد عبدالعال',phone:'01012345678'});
assert.equal(p.payload.booking.patient_id,null);assert.match(lb(p)['المريض'],/^ملف جديد — محمد عبدالعال — \u20660101\*\*\*\*678\u2069/);
// 4) the doctor does not work at 23:00 → one line + the nearest free time, nothing booked
snap={...base,availability:[{provider_id:'d1',starts_at:at('09:00'),ends_at:at('21:00')}],patients:[{id:'p1',name:'محمد عبد العال',file_no:'P-101',phone:'01000000101'}]};
p=P(ex(),snap,{},'me',now);assert.equal(p.ready,false);assert.match(p.warnings.join(' '),/الساعة 11 الصبح عدّت، ود\. دينا حسني مش موجود الساعة 11 بالليل — أقرب ميعاد فاضي/);
assert(p.alternatives.length>=1&&Date.parse(p.alternatives[0].starts_at)>now.getTime(),'the nearest free time is after now');
// a time still ahead today is untouched (no evening guess)
p=P(ex({time:'18:00'}),{...base,patients:snap.patients},{},'me',now);assert.equal(p.payload.booking.starts_at,at('18:00'));assert(!/بالليل/.test(lb(p)['الميعاد']));
// other kinds keep the plain reply (no new file) — and never «اعمله ملف الأول»
p=P(ex({intent:'cancel'}),{...base,patients:[]},{},'me',now,{book:true,collect:true,cancel:true});assert.match(p.reply,/مالقيتش ملف للمريض ده — اكتب رقم الملف أو تليفون المريض/);
console.log('PASS assistant patient lookup (logic.ts): an archive file with no phone asks the mobile once and carries it; «محمد عبدالعال» finds «محمّد عبد العال» (spaces / shadda / alef / ta marbuta / ya), «باسم X» = X, several → «اختر المريض» with codes, an archive file books by archive id, none → one question «رقم الموبايل» then a ready booking with a new file (never «اعمله ملف الأول»), «اليوم الساعة 11» at 17:19 → 23:00 if the doctor works, else one line + nearest free.');
