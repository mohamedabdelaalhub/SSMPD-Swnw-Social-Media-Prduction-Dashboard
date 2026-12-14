// ci:fast
// Meeting 2026-12-13 «الفريق مش لاقي تحديد الخدمة عند الحضور»: for cosmetic / laser / derma / psychotherapy departments «حجز موعد» shows a
// first-class choice «المريض قرر الخدمة؟» (أيوه — هختار الخدمة دلوقتي / الخدمة تتحدد عند الحضور) right under the department; it drives the SAME
// switch (the checkbox stays — rule 11), so the payload is unchanged. Other departments: no extra choice. Role: reception.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<form><label>القسم<select data-rx-dept><option value=""></option><option value="الليزر">الليزر</option><option value="التجميل">التجميل</option><option value="العلاج النفسي">العلاج النفسي</option><option value="التحاليل">التحاليل</option></select></label><div class="rx-combo-field"><select name="service_id" required><option value="">اختر</option><option value="s1">جلسة ليزر</option></select></div><select name="provider_id"><option value=""></option></select><div data-rbd></div></form>',{runScripts:'outside-only'});
const w=dom.window,d=w.document;w.SSMPDMoney={format:n=>String(n)};
w.eval(fs.readFileSync('assets/js/reception/reception-service-later.js','utf8'));
const data={services:[{id:'s1',name:'جلسة ليزر',department:'الليزر',price:500,code:'L1'}],providers:[],provider_departments:{},service_later:[{id:'ph-laser',code:'LATER-L',department:'الليزر',minutes:30},{id:'ph-cos',code:'LATER-C',department:'التجميل',minutes:30},{id:'ph-psy',code:'LATER-P',department:'العلاج النفسي',minutes:45}]};
const form=d.querySelector('form'),dept=form.querySelector('[data-rx-dept]'),sel=form.elements.service_id,fire=el=>el.dispatchEvent(new w.Event('change',{bubbles:true}));
w.SSMPDServiceLater.enhance(form,{data});
const pick=form.querySelector('[data-sl-pick]'),cb=form.querySelector('[data-sl-on]'),now=pick.querySelector('[data-sl-pick-now]'),later=pick.querySelector('[data-sl-pick-later]');
assert(cb,'the checkbox is still there (rule 11)');assert.equal(pick.hidden,true,'no department → no extra choice');
assert(pick.compareDocumentPosition(form.querySelector('[data-sl]'))&w.Node.DOCUMENT_POSITION_FOLLOWING,'the choice sits above the switch, under the department');
for(const [dep,ph] of [['الليزر','ph-laser'],['التجميل','ph-cos'],['العلاج النفسي','ph-psy']]){
 dept.value=dep;fire(dept);assert.equal(pick.hidden,false,'choice shown for '+dep);assert.equal(now.getAttribute('aria-checked'),'true');
 later.click();assert.equal(cb.checked,true,'«الخدمة تتحدد عند الحضور» turns the switch on');assert.equal(sel.value,ph,'department placeholder chosen: '+dep);
 assert.equal(later.getAttribute('aria-checked'),'true');assert.equal(form.querySelector('.rx-combo-field').hidden,true,'service list hidden');
 const p=w.SSMPDServiceLater.take({service_id:sel.value,service_later:cb.checked?'true':undefined});assert.equal(p.service_later,true,'same payload as the switch');
 now.click();assert.equal(cb.checked,false,'«هختار الخدمة دلوقتي» turns it off');assert.equal(sel.value,'');assert.equal(form.querySelector('.rx-combo-field').hidden,false);}
// the checkbox still works by itself and keeps the choice in sync
dept.value='الليزر';fire(dept);cb.checked=true;fire(cb);assert.equal(later.getAttribute('aria-checked'),'true');cb.checked=false;fire(cb);
// other departments: no extra choice (the plain switch stays)
dept.value='التحاليل';fire(dept);assert.equal(pick.hidden,true,'not shown for lab');assert.ok(form.querySelector('[data-sl-on]'));
// reschedule of a later booking in a promoted department opens with «الخدمة تتحدد عند الحضور» chosen
const f2=d.createElement('form');f2.innerHTML='<select data-rx-dept><option value="الليزر" selected>الليزر</option></select><label><select name="service_id"></select></label><select name="provider_id"></select>';d.body.appendChild(f2);
w.SSMPDServiceLater.enhance(f2,{data,appointment:{id:'a1',service_later:true}});assert.equal(f2.querySelector('[data-sl-pick]').hidden,false);assert.equal(f2.querySelector('[data-sl-pick-later]').getAttribute('aria-checked'),'true');
console.log('PASS service later visible (reception): first-class choice for laser / cosmetic / psychotherapy, drives the same switch + payload, hidden elsewhere, reschedule pre-chosen');process.exit(0);
