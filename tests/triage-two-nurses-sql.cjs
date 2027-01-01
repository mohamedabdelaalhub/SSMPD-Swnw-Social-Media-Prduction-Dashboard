// ci:fast
// 20261231950000: two nurses on one pre-examination check. Real triage_save chain (nursing_before_cost → nursing_before_vitals), invented rows. Everything is run
// alone and together with «no empty check» (20270101100000), applied before it and after it.
const assert=require('node:assert/strict'),{mig,rollback,N1,N2}=require('./helpers/patient-safety-db.cjs'),{makeTriage,NOT_EMPTY,id,WS}=require('./helpers/triage-db.cjs');
const M='triage_two_nurses',F='public.nursing_before_cost(uuid,text,jsonb)',N3=id(13),DESK=id(14);
const VF={bp:['bp_sys','bp_dia'],pulse:['pulse'],temp:['temp_c'],spo2:['spo2'],weight:['weight_kg'],sugar:['sugar_mgdl']};
// what the screen sends: every box, and a state for every vital
const form=o=>{const p={status:'recorded',allergies:null,chronic_diseases:[],chronic_other:null,chief_complaint:null,nursing_note:null,on_chronic_meds:null,chronic_meds:null,recent_surgery:null,surgery_note:null,...o};
 const st={};for(const k in VF){for(const f of VF[k])p[f]=p[f]===undefined?null:p[f];st[k]=(o.vital_states||{})[k]||(VF[k].some(f=>p[f]!=null)?'measured':'not_done');}p.vital_states=st;return p;};
const FIRST={bp_sys:180,bp_dia:110,allergies:'بنسلين',chronic_diseases:['ضغط'],chief_complaint:'صداع'};
(async()=>{for(const order of ['alone','not_empty first','not_empty after']){
 const {db,as,val,body}=await makeTriage(`insert into public.admins values('${N3}','ممرضة ج','n3@test','nursing'),('${DESK}','استقبال','d@test','reception');`);
 let n=100;const visit=async()=>{const a=id(++n);await db.query("insert into clinic_reception.appointments(id,workspace_id,patient_id) values($1,$2,$3)",[a,WS,id(50)]);return a;};
 const raw=async(who,a,p)=>{await as(who);return val('select '+F.split('(')[0]+'($1,$2,$3::jsonb) r',[WS,'triage_save',JSON.stringify({appointment_id:a,...p})]);};
 const save=(who,a,base,o,key)=>raw(who,a,{...form(o),base_revision:base,form_key:key||who+a+base});
 const row=async a=>(await db.query('select * from clinic_reception.visit_triage where appointment_id=$1',[a])).rows[0];
 const bp=r=>[r.bp_sys,r.bp_dia,r.vital_states.bp];let a,r,res;
 const eq=(x,y,m)=>assert.deepEqual(x,y,order+': '+(m||''));

 if(order==='alone'){a=await visit();await raw(N1,a,form(FIRST));await raw(N2,a,form({weight_kg:71}));r=await row(a);eq([r.allergies,r.bp_sys],[null,null],'the fault exists before the migration');}
 if(order==='not_empty first')await db.exec(NOT_EMPTY);
 const before=await body(F);await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 if(order==='not_empty after')await db.exec(NOT_EMPTY);

 // 1. an empty box, «رفض» and «متعملش» of an older form do not touch a colleague's reading; the answer names what stayed, with its value
 for(const st of ['not_done','refused','measured']){a=await visit();await save(N1,a,0,FIRST);res=await save(N2,a,0,{weight_kg:71,vital_states:{bp:st}});r=await row(a);
  eq([...bp(r),+r.weight_kg,r.allergies,r.chief_complaint,r.chronic_diseases],[180,110,'measured',71,'بنسلين','صداع',['ضغط']],st);
  eq([...res.kept].sort(),['allergies','bp','chief_complaint','chronic_diseases']);eq(res.kept_values,{bp:'180/110'});}
 // a reading the older form still shows does not come back over the correction; a real reading does replace «رفض»
 a=await visit();await save(N1,a,0,FIRST);await save(N1,a,1,{...FIRST,bp_sys:140,bp_dia:90});res=await save(N2,a,1,{...FIRST,pulse:80});eq(bp(await row(a)),[140,90,'measured']);eq(res.kept,['bp']);
 a=await visit();await save(N1,a,0,{pulse:70,vital_states:{bp:'refused'}});res=await save(N2,a,0,{weight_kg:71});eq(bp(await row(a))[2],'refused');assert(res.kept.includes('bp'));
 res=await save(N2,a,0,{weight_kg:71,bp_sys:120,bp_dia:80});eq(bp(await row(a)),[120,80,'measured'],'her reading replaces a refusal');
 await save(N2,a,0,{weight_kg:71});eq(bp(await row(a))[0],null,'and it is hers to clear');

 // 2. two different readings: nothing is saved, both are named with the colleague, and the next save goes on from the current check
 a=await visit();await save(N1,a,0,{...FIRST,pulse:88});res=await save(N2,a,0,{bp_sys:150,bp_dia:90,weight_kg:71,allergies:'أسبرين'});
 eq([res.ok,res.conflict,res.revision],[false,true,1]);assert.match(res.message,/180\/110 بواسطة ممرضة أ/);assert.match(res.message,/في نموذجك 150\/90/);
 r=await row(a);eq([...bp(r),r.revision,r.weight_kg,r.allergies],[180,110,'measured',1,null,'بنسلين'],'nothing was written');eq(await val("select count(*)::int from clinic_reception.visit_triage_log where appointment_id=$1",[a]),2);
 const t=res.triage;eq([t.bp_sys,t.bp_dia,t.pulse,t.weight_kg,t.allergies,t.chief_complaint,t.vital_states.pulse],[150,90,88,71,'بنسلين، أسبرين','صداع','measured'],'what she typed is in the boxes, with the rest of the current check');
 res=await save(N2,a,res.revision,t);r=await row(a);eq([res.ok,...bp(r),r.pulse,r.allergies],[true,150,90,'measured',88,'بنسلين، أسبرين'],'after she saw both');
 a=await visit();await save(N1,a,0,FIRST);res=await save(N2,a,0,{bp_sys:180,bp_dia:110,pulse:70});eq([res.ok,res.kept.includes('bp')],[true,false],'the same reading twice is no conflict');
 res=await save(N2,a,0,{pulse:70});eq(bp(await row(a))[0],180,'and it stays the colleague’s as well');
 a=await visit();await save(N1,a,0,{pulse:70});await save(N3,a,1,{pulse:70,temp_c:37});res=await save(N2,a,0,{pulse:95});assert.match(res.message,/70 بواسطة ممرضة أ/,'the one who measured, not the last one who saved');

 // 3. texts: both stay, whatever they say; the longer one is not taken for the other
 for(const [x,y] of [['بنسلين','مفيش حساسية من بنسلين'],['مفيش حساسية من بنسلين','بنسلين'],['بنسلين','لا يوجد'],['لا يوجد','بنسلين']]){a=await visit();await save(N1,a,0,{allergies:x});res=await save(N2,a,0,{allergies:y});eq((await row(a)).allergies,x+'، '+y);eq(res.kept,['allergies']);}
 for(const f of ['chief_complaint','nursing_note','chronic_other','chronic_meds','surgery_note']){const yn={chronic_meds:'on_chronic_meds',surgery_note:'recent_surgery'}[f],o=v=>yn?{[yn]:true,[f]:v}:{[f]:v};
  a=await visit();await save(N1,a,0,o('نص أ'));await save(N2,a,0,o('ليس نص أ'));eq((await row(a))[f],'نص أ، ليس نص أ',f);}
 a=await visit();await save(N1,a,0,{on_chronic_meds:true,chronic_meds:'دواء أ'});res=await save(N2,a,0,{on_chronic_meds:false});r=await row(a);eq([r.on_chronic_meds,r.chronic_meds],[true,'دواء أ']);eq([...res.kept].sort(),['chronic_meds','on_chronic_meds']);
 a=await visit();await save(N1,a,0,{on_chronic_meds:true,chronic_meds:'أ'});await save(N1,a,1,{on_chronic_meds:false});await save(N2,a,1,{on_chronic_meds:true,chronic_meds:'ب'});r=await row(a);eq([r.on_chronic_meds,r.chronic_meds],[true,'ب'],'a text never sits behind a «لا»');
 a=await visit();await save(N1,a,0,{allergies:'أ'.repeat(200)});res=await save(N2,a,0,{allergies:'ب'.repeat(200)});eq(res.ok,false);assert.match(res.message,/أطول من 300/);eq((await row(a)).allergies.length,200);
 a=await visit();await save(N1,a,0,{chronic_diseases:['سكر']});await save(N1,a,1,{chronic_diseases:['ضغط'],pulse:70});await save(N2,a,1,{chronic_diseases:['سكر','قلب']});eq((await row(a)).chronic_diseases,['ضغط','قلب'].sort(),'added up; what the colleague took out does not come back');

 // 4. the same form twice (the answer of the first save was lost): what she sends now wins, a cleared box included, and nobody is blamed
 a=await visit();await save(N1,a,0,{...FIRST,pulse:80});res=await save(N1,a,0,{bp_sys:150,bp_dia:90});r=await row(a);eq([res.ok,res.kept,...bp(r),r.pulse,r.allergies,r.chief_complaint,r.chronic_diseases],[true,[],150,90,'measured',null,null,null,[]]);
 // … also when her first save had met a colleague's: his stay, hers change
 a=await visit();await save(N1,a,0,{bp_sys:180,bp_dia:110,allergies:'بنسلين',chronic_diseases:['ضغط']});for(const [o,want] of [[{pulse:80,allergies:'أسبرين',chronic_diseases:['سكر']},[180,80,'بنسلين، أسبرين',['سكر','ضغط']]],[{pulse:80,allergies:'أسبرين',chronic_diseases:['سكر']},[180,80,'بنسلين، أسبرين',['سكر','ضغط']]],[{allergies:'أسبرين ومشتقاته'},[180,null,'بنسلين، أسبرين ومشتقاته',['ضغط']]],[{weight_kg:70},[180,null,'بنسلين',['ضغط']]]]){
  res=await save(N2,a,0,o);r=await row(a);eq([r.bp_sys,r.pulse,r.allergies,r.chronic_diseases],want,JSON.stringify(o));}
 // … and when a colleague worked on it in between
 a=await visit();await save(N2,a,0,{pulse:80,allergies:'أسبرين'});await save(N1,a,1,{pulse:80,allergies:'أسبرين وبنسلين',bp_sys:180,bp_dia:110});await save(N2,a,0,{allergies:'أسبرين'});r=await row(a);eq([r.bp_sys,r.pulse,r.allergies],[180,null,'أسبرين وبنسلين']);
 // … a second window of the same nurse is another form: nothing is lost there either, and the message does not blame a colleague
 a=await visit();await save(N1,a,0,{bp_sys:180,bp_dia:110},'tab1');res=await save(N1,a,0,{weight_kg:70},'tab2');r=await row(a);eq([r.bp_sys,+r.weight_kg],[180,70]);
 res=await save(N1,a,0,{bp_sys:120,bp_dia:80},'tab3');eq(res.ok,false);assert.match(res.message,/من نموذج آخر مفتوح بحسابك/);assert.doesNotMatch(res.message,/بواسطة/);
 // … a value the colleague took back does not return with the repeated save
 a=await visit();await save(N1,a,0,{bp_sys:250,bp_dia:110,pulse:80});await save(N1,a,1,{pulse:80});for(let i=0;i<2;i++){await save(N2,a,1,{bp_sys:250,bp_dia:110,pulse:80,weight_kg:60});eq(bp(await row(a))[0],null);}

 // 5. a page opened before the release (no revision)
 a=await visit();res=await raw(N1,a,form(FIRST));eq([res.ok,res.revision],[true,1],'the first save');
 for(const who of [N1,N2])for(const o of [{weight_kg:71},{...FIRST,bp_sys:150},{...FIRST,allergies:null}])await assert.rejects(()=>raw(who,a,form(o)),/حدّث الصفحة/);
 eq((await row(a)).revision,1);eq((await raw(N2,a,form(FIRST))).revision,2,'the same content is saved');res=await raw(N2,a,{...form(FIRST),status:'draft'});eq(res.status,'recorded');

 // 6. the up-to-date form corrects and clears every box
 a=await visit();const ALL={...FIRST,pulse:80,temp_c:37,spo2:98,weight_kg:70,sugar_mgdl:100,on_chronic_meds:true,chronic_meds:'أ',recent_surgery:true,surgery_note:'ب',chronic_other:'ج',nursing_note:'د'};
 let rev=(await save(N1,a,0,ALL)).revision;rev=(await save(N2,a,rev,{...ALL,bp_sys:150,allergies:'أسبرين'})).revision;r=await row(a);eq([r.bp_sys,r.allergies],[150,'أسبرين']);
 res=await save(N2,a,rev,{nursing_note:'أعيد الفحص'});r=await row(a);eq([res.kept,...bp(r),r.pulse,r.temp_c,r.spo2,r.weight_kg,r.sugar_mgdl,r.allergies,r.chronic_meds,r.surgery_note,r.chronic_other,r.chief_complaint,r.chronic_diseases],[[],null,null,'not_done',null,null,null,null,null,null,null,null,null,null,[]]);

 // 7. half a pressure in a colleague's draft: a correct save goes through, and the number stays on the check
 a=await visit();await save(N1,a,0,{status:'draft',bp_sys:180});res=await save(N2,a,0,{weight_kg:71,nursing_note:'هادئ'});r=await row(a);
 eq([res.ok,res.status,+r.weight_kg,...bp(r)],[true,'recorded',71,null,null,'not_done']);assert.match(r.nursing_note,/^هادئ، ضغط الدم: الانقباضي 180 فقط، قياس غير مكتمل بواسطة ممرضة أ$/);assert.match(res.kept_values.bp,/180/);
 await save(N2,a,0,{weight_kg:72});r=await row(a);assert.match(r.nursing_note,/180 فقط/,'also after the same form is saved again');assert.doesNotMatch(r.nursing_note,/هادئ/);
 a=await visit();await save(N1,a,0,{status:'draft',bp_sys:180});await save(N2,a,0,{status:'draft',weight_kg:71});eq(bp(await row(a)),[180,null,'measured'],'a draft may stay half written');
 a=await visit();await save(N1,a,0,{status:'draft',bp_sys:180});await save(N2,a,0,{bp_sys:180,bp_dia:110});eq(bp(await row(a)),[180,110,'measured'],'she completed it');
 a=await visit();await save(N1,a,0,{status:'draft',bp_sys:180});res=await save(N2,a,0,{bp_sys:150,bp_dia:90});eq(res.ok,false);assert.match(res.message,/الانقباضي 180 فقط بواسطة ممرضة أ/);
 a=await visit();await save(N1,a,0,{status:'draft',vital_states:{pulse:'measured'},chief_complaint:'ألم'});eq((await save(N2,a,0,{weight_kg:71})).ok,true,'«اتقاس» with no number in a draft');
 if(order!=='alone'){a=await visit();await save(N1,a,0,FIRST);await assert.rejects(()=>save(N2,a,1,{bp_sys:180}),/رقمين ضغط الدم/,'her own half pressure is still refused');await assert.rejects(async()=>raw(N2,await visit(),{base_revision:0,status:'recorded'}),/لسه ما كتبتش/);}

 // a draft on an old form does not take the check away from the doctor; who may not save is told nothing; the helpers are closed
 a=await visit();await save(N1,a,0,FIRST);eq((await save(N2,a,0,{status:'draft',weight_kg:71})).status,'recorded');
 for(const b of [0,undefined])await assert.rejects(()=>save(DESK,a,b,{bp_sys:150,bp_dia:90}),e=>/التمريض بس/.test(e.message)&&!/180/.test(e.message));
 eq(await val("select count(*)::int from pg_proc p where p.proname like 'triage\\_%' and p.pronamespace='clinic_reception'::regnamespace and (p.proacl is null or exists(select 1 from aclexplode(p.proacl) x where x.grantee=0))"),0);
 // the client cannot hand in its own answer
 a=await visit();res=await raw(N1,a,{...form({pulse:70}),base_revision:0,refused:{ok:true},kept:['bp'],kept_values:{bp:'1'}});eq([res.revision,res.kept,res.kept_values],[1,[],{}]);

 await db.exec(rollback(M));eq(await body(F),before,'rollback letter for letter');eq(await val("select to_regprocedure('clinic_reception.triage_norm(jsonb)')::text"),null);await db.exec(mig(M));await db.close();}
 console.log('PASS triage: two nurses on one check, alone and with «no empty check» before and after it');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
