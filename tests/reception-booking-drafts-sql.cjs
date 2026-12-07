// ci:fast
// «استكمل لاحقاً» / «حجوزات مش مكتملة» booking drafts (20261206230000, owner 2026-12-06): every reception member of the workspace sees
// every draft with who started it; a draft never books anything; expired drafts (24 h after start) are gone; no direct table access.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
(async()=>{const b=await boot([]);const {db,as,owner,call,id}=b;
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.startsWith(n)),'utf8');
 try{await db.exec('reset role');
  const M=mig('20261206230000');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const ws=(await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('live','live',$1) returning id",[id(1)]))[0].id;
  const ws2=(await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('other','trial',$1) returning id",[id(1)]))[0].id;
  await owner("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await owner("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
  await owner("insert into admins(id,name,role) values($1,'منى (استقبال)','reception'),($2,'أحمد (استقبال)','reception'),($3,'مشاهد','reception')",[id(8),id(9),id(10)]);
  await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3),($1,$4,$3),($1,$5,$6)",[ws,id(8),['book','view'],id(9),id(10),['view']]);
  const pat=(await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F1','سلمى عادل','0100',$2) returning id",[ws,id(1)]))[0].id;
  const pat2=(await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F2','بره','0101',$2) returning id",[ws2,id(1)]))[0].id;
  const apps=async()=>+(await owner("select count(*) n from clinic_reception.appointments"))[0].n,before=await apps();
  const x=(a,p)=>call('clinic_reception_booking_draft',[ws,a,p]);
  // a view-only member cannot save or list drafts
  await as(10);await assert.rejects(()=>x('list',{}));await assert.rejects(()=>x('save',{step:1}));
  // Mona saves at step 2, Ahmed sees it with her name and continues it
  await as(8);const s=await x('save',{patient_id:pat,patient_label:'سلمى عادل — F1',step:2,values:{source:'facebook',payer_kind:'contract'}});assert.ok(s.id);
  const left=Date.parse(s.expires_at)-Date.now();assert.ok(left>23.9*3600e3&&left<=24*3600e3+5e3,'expires 24 h after start');
  await as(9);let L=await x('list',{});assert.equal(L.length,1);assert.equal(L[0].created_by_name,'منى (استقبال)');assert.equal(L[0].step,2);assert.equal(L[0].values.source,'facebook');assert.equal(L[0].patient_label,'سلمى عادل — F1');
  await x('save',{id:s.id,patient_id:pat,patient_label:'سلمى عادل — F1',step:3,values:{source:'facebook',payer_kind:'contract',service_id:'x'}});
  L=await x('list',{});assert.equal(L[0].step,3);assert.equal(L[0].created_by_name,'منى (استقبال)','started-by stays');assert.equal(L[0].updated_by_name,'أحمد (استقبال)');
  assert.equal(await apps(),before,'a draft never books anything');
  // new patient (no file yet) is fine; patient of another workspace refused; bad step / bad values refused
  await x('save',{patient_label:'مريض جديد',step:1,values:{}});
  await assert.rejects(()=>x('save',{patient_id:pat2,step:1,values:{}}),/خارج المساحة/);
  await assert.rejects(()=>x('save',{step:5,values:{}}),/الخطوة/);
  await assert.rejects(()=>x('save',{step:1,values:{big:'x'.repeat(40000)}}),/أكبر من المسموح/);
  await assert.rejects(()=>x('save',{id:'40000000-0000-4000-8000-000000000999',step:1,values:{}}),/مش موجودة/);
  await assert.rejects(()=>x('nope',{}),/غير معروف/);
  // another workspace sees none of them
  await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)",[ws2,id(8),['book','view']]);
  await as(8);assert.equal((await call('clinic_reception_booking_draft',[ws2,'list',{}])).length,0);
  // expired drafts disappear by themselves
  await owner("update clinic_reception.booking_drafts set expires_at=now()-interval '1 minute' where id=$1",[s.id]);
  await as(8);L=await x('list',{});assert.equal(L.length,1);assert.equal(L[0].patient_label,'مريض جديد');
  assert.equal(+(await owner("select count(*) n from clinic_reception.booking_drafts where id=$1",[s.id]))[0].n,0,'expired row removed');
  // delete (✕)
  await as(8);await x('delete',{id:L[0].id});assert.equal((await x('list',{})).length,0);
  // no direct table access
  await as(8);await assert.rejects(()=>db.query('select * from clinic_reception.booking_drafts'));
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261206230000_reception_booking_drafts.rollback.sql','utf8'));
  assert.equal((await db.query("select to_regclass('clinic_reception.booking_drafts') t")).rows[0].t,null);
  console.log('PASS booking drafts: book-capability members only, shared across reception with who started it, never books, 24 h expiry, workspace-scoped, size/step guards, no direct access, rollback clean.');
 }finally{await db.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
