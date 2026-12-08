// ci:fast
// «✦ مساعد الاستقبال» — a refund that already left, in logic.ts (owner 2026-12-08, PR C). The cases / staff / open drawers come from the
// screen's own clinic_reception_refund_settlement('cases' / 'options') as the member (index.ts), the case from the click when more than one.
// Every field the screen requires is asked, never assumed — except «مين اللي دفع» = the speaker (marked «افتراضي»); the doctor's fee
// on whom is NEVER assumed; drawer = the payer's OPEN drawer only; InstaPay / bank need the number; paid_at never in the future.
const assert=require('node:assert/strict'),fs=require('node:fs'),ts=require('typescript'),vm=require('node:vm');
const out=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const m={exports:{}};vm.runInNewContext(out,{module:m,exports:m.exports,require,Intl,Date,Math,JSON,String,Number,Object,Array,RegExp,Set});const L=m.exports;
const idx=fs.readFileSync('supabase/functions/reception-assistant/index.ts','utf8');
assert(/pick\.invoice_id/.test(idx),'the picked case comes from the click');
assert(/clinic_reception_refund_settlement[\s\S]{0,80}"cases"/.test(idx)&&/clinic_reception_refund_settlement[\s\S]{0,80}"options"/.test(idx),'cases / options from the screen RPC, as the user');
const now=new Date('2026-12-08T14:00:00Z'),D='2026-12-08';Date.now=()=>now.getTime();
const P=(...a)=>JSON.parse(JSON.stringify(L.propose(...a)));
const snap={patients:[{id:'p1',name:'منى تجربة',file_no:'DEMO-001',phone:'01000000042'}],providers:[],services:[],appointments:[],visits:[],orders:[],invoices:[],shifts:[],availability:[]};
const ctx={cases:[{invoice_id:'i1',reference:'RX-101',file_no:'DEMO-001',service:'كشف جلدية',doctor:'د. أحمد مثال',amount:300,paid:300,created_at:'2026-12-08T09:00:00Z'},
                  {invoice_id:'i2',reference:'RX-102',file_no:'DEMO-001',service:'صبغة',doctor:'د. أحمد مثال',amount:200,paid:200,created_at:'2026-12-07T09:00:00Z'},
                  {invoice_id:'i9',reference:'RX-109',file_no:'OTHER-9',service:'كشف',paid:100,created_at:'2026-12-08T09:00:00Z'}],
  staff:[{id:'me',name:'نهى (استقبال)'},{id:'s2',name:'سارة تجربة'}],shifts:[{id:'sh1',cashier_id:'me',owner:'نهى (استقبال)',register:'درج 1'}]};
const CAN={book:true,collect:true,refund:true};
const ex=o=>({intent:'refund',patient_name:'منى تجربة',patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,refund_from:null,paid_by_name:null,fee_on:null,reference:null,...o});
const lb=p=>Object.fromEntries(p.bullets.map(b=>[b.label,b.value]));
const full={amount_said:200,day:'النهارده',time:'15:00',refund_from:'درج ورديتي',reason:'شكوى من الخدمة — المريضة مش راضية',fee_on:'على المركز'};
// no permission → nothing proposed
assert.match(P(ex(full),snap,{},'me',now,{book:true,collect:true,refund:false},ctx).reply,/مالوش صلاحية تسجيل الاسترداد/);
// two cases of the patient (the other patient's is not listed) → pick list by invoice
let p=P(ex(full),snap,{},'me',now,CAN,ctx);
assert.deepEqual(p.bookings.map(b=>[b.id,b.pick]),[['i1','invoice'],['i2','invoice']]);assert.match(p.bookings[0].label,/RX-101 — كشف جلدية — د\. أحمد مثال — مدفوع 300/);assert.equal(p.action,null);
// picked → ready, every field
p=P(ex({...full,invoice_id:'i1'}),snap,{},'me',now,CAN,ctx);
assert.equal(p.ready,true,JSON.stringify(p));assert.equal(p.action,'hold_refund');
assert.deepEqual(p.payload,{invoice_id:'i1',amount:'200',paid_at:L.cairoISO(D,'15:00'),paid_by:'me',channel:'shift',shift_id:'sh1',reference:null,reason_kind:'service',reason:'شكوى من الخدمة — المريضة مش راضية',fee_policy:'center'});
assert.match(lb(p)['مين اللي دفع'],/نهى \(استقبال\) \(إنت\)/);assert(p.bullets.find(b=>b.label==='مين اللي دفع').assumed,'the payer = the speaker is marked assumed');
assert.match(lb(p)['اتدفع منين'],/درج وردية نهى .* بيقل بالمبلغ بعد الاعتماد/);assert.match(lb(p)['الأتعاب على مين'],/المركز يتحمّل بالكامل/);
assert.match(lb(p)['اللي هيحصل'],/مفيش أي رقم بيتغيّر قبل الاعتماد/);assert.match(lb(p)['الاعتماد'],/المدير المالي .* اللي سجّل الطلب ما يعتمدوش/);
// by service name → the case without the pick
assert.equal(P(ex({...full,service:'صبغة'}),snap,{},'me',now,CAN,ctx).payload.invoice_id,'i2');
// the fee on whom is never assumed
p=P(ex({...full,invoice_id:'i1',fee_on:null}),snap,{},'me',now,CAN,ctx);assert.equal(p.ready,false);assert(p.missing.includes('fee_policy'));assert.match(lb(p)['الأتعاب على مين'],/حدّد: المركز يتحمّل، أو تتحصّل من الطبيب/);
p=P(ex({...full,invoice_id:'i1',fee_on:'على الدكتور'}),snap,{},'me',now,CAN,ctx);assert.equal(p.payload.fee_policy,'doctor');assert.match(lb(p)['الأتعاب على مين'],/مديونية عليه/);
// amount / when / reason missing → asked
p=P(ex({...full,invoice_id:'i1',amount_said:null}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('amount'));
p=P(ex({...full,invoice_id:'i1',time:null}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('paid_at'));assert.match(lb(p)['امتى اتدفع'],/اكتب الساعة/);
p=P(ex({...full,invoice_id:'i1',reason:'زعل'}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('reason'));
// in the future → refused; yesterday → yesterday
p=P(ex({...full,invoice_id:'i1',time:'23:00'}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('paid_at'));assert.match(lb(p)['امتى اتدفع'],/لسه ماجاش/);
p=P(ex({...full,invoice_id:'i1',day:'امبارح',time:'20:00'}),snap,{},'me',now,CAN,ctx);assert.equal(p.payload.paid_at,L.cairoISO('2026-12-07','20:00'));
// over the paid amount → a warning (the server refuses it anyway)
p=P(ex({...full,invoice_id:'i1',amount_said:500}),snap,{},'me',now,CAN,ctx);assert.match(p.warnings.join(' '),/دافع 300 ج\.م بس/);
// the drawer must be the payer's OPEN drawer
p=P(ex({...full,invoice_id:'i1',paid_by_name:'سارة'}),snap,{},'me',now,CAN,ctx);assert.equal(p.ready,false);assert.match(lb(p)['اتدفع منين'],/مفيش درج مفتوح باسم سارة تجربة — الوردية المقفولة ما بتتعدلش/);
// pocket of another person → custody
p=P(ex({...full,invoice_id:'i1',paid_by_name:'سارة',refund_from:'من جيبها'}),snap,{},'me',now,CAN,ctx);
assert.equal(p.ready,true);assert.deepEqual([p.payload.channel,p.payload.paid_by,p.payload.shift_id],['pocket','s2',null]);assert.match(lb(p)['اتدفع منين'],/عهدة على المركز/);
// unknown payer → asked
p=P(ex({...full,invoice_id:'i1',paid_by_name:'كريم'}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('paid_by'));
// InstaPay needs the number
p=P(ex({...full,invoice_id:'i1',refund_from:'انستاباي'}),snap,{},'me',now,CAN,ctx);assert(p.missing.includes('reference'));
p=P(ex({...full,invoice_id:'i1',refund_from:'انستاباي',reference:'IP-5566'}),snap,{},'me',now,CAN,ctx);assert.deepEqual([p.payload.channel,p.payload.reference],['instapay','IP-5566']);
// reason line: no repeat; the kind in brackets when not said
assert.equal(lb(P(ex({...full,invoice_id:'i1'}),snap,{},'me',now,CAN,ctx))['السبب'],'شكوى من الخدمة — المريضة مش راضية');
assert.equal(lb(P(ex({...full,invoice_id:'i1',reason:'اتأخرت عليها ساعة'}),snap,{},'me',now,CAN,ctx))['السبب'],'اتأخرت عليها ساعة (الانتظار)');
// reason kinds
assert.equal(P(ex({...full,invoice_id:'i1',reason:'السعر كان غالي عليها'}),snap,{},'me',now,CAN,ctx).payload.reason_kind,'price');
assert.equal(P(ex({...full,invoice_id:'i1',reason:'اتأخرت عليها ساعة'}),snap,{},'me',now,CAN,ctx).payload.reason_kind,'wait');
assert.equal(P(ex({...full,invoice_id:'i1',reason:'ظروف عائلية طارئة'}),snap,{},'me',now,CAN,ctx).payload.reason_kind,'other');
// no paid case
assert.match(P(ex(full),snap,{},'me',now,CAN,{...ctx,cases:[]}).reply,/مالقيتش حالة مدفوعة/);
console.log('PASS assistant refund (logic.ts): cases from the screen RPC + pick by invoice, every field asked (fee on whom never assumed), payer = speaker marked assumed, open drawer of the payer only, pocket = custody, InstaPay number, paid_at not in the future, reason kinds, payload = the screen\'s «file».');
