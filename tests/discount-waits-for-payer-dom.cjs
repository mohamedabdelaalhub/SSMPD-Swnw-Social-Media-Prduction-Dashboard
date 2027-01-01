// ci:fast
// L-F02: the 40% of a pasted «فيزيتا شامل» message, filled in before anyone picked who pays, waits and comes back with «المريض بيدفع»; with another payer it is off and said so.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<form data-payer="none"><select name="patient_id"><option value="p1" selected>مريض</option></select><div data-rpk></div><div class="rx-combo-field"></div><select name="service_id"><option value="s1" selected>كشف</option></select><input name="package_id" value=""><input name="day" value="2027-01-02"></form>',{runScripts:'outside-only'}),w=dom.window,d=w.document,said=[];
w.SSMPDToast={show:(m,k)=>said.push([k,m])};w.SSMPDDb={client:{rpc:()=>Promise.resolve({data:{}})}};w.eval(fs.readFileSync('assets/js/reception/reception-booking-discount.js','utf8'));
const form=d.querySelector('form');w.SSMPDReceptionBookingDiscount.enhance(form,{data:{services:[{id:'s1',price:600}],patients:[{id:'p1',name:'مريض'}]},workspace:'ws1'});
const fire=(el,t)=>el.dispatchEvent(new w.Event(t||'change',{bubbles:true})),fd=()=>{const o={};new w.FormData(form).forEach((v,k)=>o[k]=v);return o;},on=form.querySelector('[data-rbd-on]'),box=on.closest('.rbd')||on.closest('[data-rbd]');
const pay=k=>{form.setAttribute('data-payer',k);fire(form.elements.service_id);};
// what reception-vezeeta-paste.js does on «املا الحجز من الرسالة»
on.checked=true;fire(on);const vz=form.querySelector('input[name="discount_kind"][value="vezeeta"]');vz.checked=true;fire(vz);const sms=form.elements.discount_proof_text;sms.value='Dear Doctor X, You received a new Shamel booking A - 01000000000 Tomorrow - Hadayek El-Ahram';fire(sms);
assert.equal(on.checked,false,'no payer yet: nothing is sent');assert(!('discount_kind' in fd()));assert.equal(said.length,0,'nothing to say while nobody was picked');
pay('contract');pay('contract');assert(!('discount_kind' in fd()));assert.equal(said.length,1,'said once');assert.match(said[0][1],/الخصم اتشال من الحجز ده/);
pay('cash');let v=fd();assert.equal(on.checked,true);assert.deepEqual([v.discount_kind,v.discount_percent,v.discount_proof_text],['vezeeta','40',sms.value]);assert.match(form.querySelector('[data-rbd-sum]').textContent,/360/);
// a package: off, said; the package taken off: back
form.elements.package_id.value='k1';fire(form.elements.package_id);assert(!('discount_kind' in fd()));assert.equal(said.length,2);assert.match(said[1][1],/من غير باكج/);form.elements.package_id.value='';fire(form.elements.package_id);assert.equal(fd().discount_kind,'vezeeta');
// taken off by hand: stays off
on.checked=false;fire(on);pay('contract');pay('cash');assert.equal(on.checked,false);assert.equal(said.length,2);
console.log('PASS the message discount waits for the payer and is never lost without a word');process.exit(0);
