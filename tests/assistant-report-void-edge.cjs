// ci:fast
// «✦ مساعد الاستقبال» — mistake report / service cancel in logic.ts (owner 2026-12-08). From the snapshot only: today's visit of the patient
// (pick list when more than one), the error kind from the staff's words (سعر/خصم/نقابة → price, مصدر → source, دافع → other…),
// what happened required, «الاعتماد» = the accounts + the financial manager; void: the visit's services (pick list, by name when said),
// not executed → cancelled at once, executed → a request to the accounts; reason required; payloads for hold_report / hold_void.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const out=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp,Set});const L=m.exports;
assert(/pick\.order_id/.test(fs.readFileSync('supabase/functions/reception-assistant/index.ts','utf8')),'the picked service comes from the click');
const now=new Date('2026-12-07T10:00:00Z'),D='2026-12-07',at=h=>L.cairoISO(D,h);Date.now=()=>now.getTime();
const P=(...a)=>JSON.parse(JSON.stringify(L.propose(...a)));
const snap={patients:[{id:'p1',name:'منى تجربة',file_no:'DEMO-001',phone:'01000000042'}],providers:[{id:'d1',name:'د. أحمد مثال',department:'جلدية',active:true}],
 services:[{id:'s1',name:'كشف جلدية',department:'جلدية',price:300,minutes:30},{id:'s2',name:'صبغة',department:'جلدية',price:200,minutes:15}],
 appointments:[{id:'a1',provider_id:'d1',service_id:'s1',patient_id:'p1',status:'arrived',starts_at:at('11:00'),ends_at:at('11:30')}],
 visits:[{id:'v1',appointment_id:'a1',patient_id:'p1',opened_at:at('11:05'),status:'open'}],
 orders:[{id:'o1',visit_id:'v1',service_id:'s1',status:'completed',snapshot:{name:'كشف جلدية'}},{id:'o2',visit_id:'v1',service_id:'s2',status:'ordered',snapshot:{name:'صبغة'}},{id:'o3',visit_id:'v1',service_id:'s2',status:'cancelled',snapshot:{name:'صبغة قديمة'}}],
 invoices:[],shifts:[],availability:[]};
const ex=o=>({intent:'report_error',patient_name:'منى تجربة',patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,...o});
const lb=p=>Object.fromEntries(p.bullets.map(b=>[b.label,b.value]));
// report: discount → price, ready
let p=P(ex({error_kind:'خصم النقابة',reason:'خصم النقابة ناقص — كان 20% واتحسب 10%'}),snap,{},'me',now);
assert.equal(p.ready,true,JSON.stringify(p));assert.equal(p.action,'hold_report');assert.deepEqual(p.payload,{appointment_id:'a1',kind:'price',description:'خصم النقابة ناقص — كان 20% واتحسب 10%'});
assert.equal(lb(p)['نوع الغلطة'],'سعر / خصم غلط');assert.match(lb(p)['الاعتماد'],/الحسابات .* والمدير المالي بيعتمد/);
assert.equal(P(ex({error_kind:'مصدر',reason:'المصدر غلط — كان فيسبوك'}),snap,{},'me',now).payload.kind,'source');
assert.equal(P(ex({error_kind:'الدافع',reason:'الدافع غلط — المفروض شركة'}),snap,{},'me',now).payload.kind,'other');
// missing kind / description
p=P(ex({reason:'فيه حاجة غلط في الحساب'}),snap,{},'me',now);assert.equal(p.ready,false);assert(p.missing.includes('kind'));
p=P(ex({error_kind:'سعر'}),snap,{},'me',now);assert.equal(p.ready,false);assert(p.missing.includes('reason'));
// no visit today
p=P(ex({error_kind:'سعر',reason:'السعر غلط خالص'}),{...snap,visits:[]},{},'me',now);assert.match(p.reply,/مالقيتش زيارة النهارده/);assert.equal(p.action,null);
// void: two live services → pick list (cancelled one not listed)
const vx=o=>ex({intent:'void_service',...o});
p=P(vx({reason:'ما اتعملتش'}),snap,{},'me',now);assert.deepEqual(p.bookings.map(b=>[b.id,b.pick]),[['o1','order'],['o2','order']]);assert.match(p.bookings[1].label,/صبغة — لسه ما اتنفذتش/);
// by name → not executed → at once
p=P(vx({service:'صبغة',reason:'ما اتعملتش'}),snap,{},'me',now);
assert.equal(p.ready,true);assert.equal(p.action,'hold_void');assert.deepEqual(p.payload,{order_id:'o2',reason:'ما اتعملتش'});
assert.match(lb(p)['اللي هيحصل'],/بتتلغي من الزيارة على طول/);assert.match(lb(p)['الاعتماد'],/مش محتاج/);
// picked executed → request to the accounts
p=P(vx({order_id:'o1',reason:'اتسجل بالغلط'}),snap,{},'me',now);
assert.equal(p.ready,true);assert.match(lb(p)['اللي هيحصل'],/بلاغ للحسابات/);assert.match(lb(p)['الاعتماد'],/المدير المالي بيعتمد/);
// reason required
p=P(vx({service:'صبغة'}),snap,{},'me',now);assert.equal(p.ready,false);assert.equal(lb(p)['السبب'],'اكتب سبب الإلغاء');
// rights
p=P(ex({error_kind:'سعر',reason:'السعر غلط خالص'}),snap,{},'me',now,{book:true,collect:false,report:false,void:false});assert.match(p.reply,/مالوش صلاحية البلاغات/);
console.log('PASS assistant report / void logic: today\'s visit, error kind from the words (price / source / other), what happened required, accounts + financial manager approval line, no visit today, service pick list (cancelled hidden), by name, not executed = at once, executed = request to the accounts, reason required, rights.');
