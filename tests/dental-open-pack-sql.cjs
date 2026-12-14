// ci:fast
// 20261214120000 «العبوة المفتوحة» (owner 2026-12-13: the nurse records dental consumption by hand per visit; store-level packs) on PGlite.
// Reuses the LIVE reception chain + people + dental store / service / nurse of tests/supplies-performer-vitals-sql.cjs (its setup, cut before
// its scenario), applies this file, then: head nursing enables an item (a patient-billable one refused, a nurse cannot edit), the nurse's
// «تنفيذ وتسجيل المستلزمات» list carries the quick amounts, «كتير» = 0.5 of a unit leaves the store, a bigger portion splits across two packs,
// «العبوة خلصت» records the remainder for that patient and takes the chosen amount from the next pack, «اتبهدلت» closes a pack with a reason,
// other lines are unchanged, a missing amount is refused; exact rollback restores the performer RPC body.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const SRC=fs.readFileSync(path.join(__dirname,'supplies-performer-vitals-sql.cjs'),'utf8');
const MARK='// A) gate + scope';assert(SRC.includes(MARK)&&SRC.includes('async function bodyFn(){'),'supplies-performer-vitals-sql.cjs markers moved; update this test');
const fnHead=SRC.slice(SRC.indexOf('async function bodyFn(){'),SRC.indexOf(MARK));
const scenario=`
const OP='supabase/migrations/20261214120000_dental_open_pack.sql',OPRB='supabase/rollbacks/20261214120000_dental_open_pack.rollback.sql';
{const L=require('fs').readFileSync('tests/dental-open-pack-live-rollback.sql','utf8'),M=require('fs').readFileSync(OP,'utf8');
 assert.equal(L.split('-- >>> body >>>\\n')[1].split('\\n-- <<< body <<<')[0],M.split('\\nbegin;\\n')[1].split('\\ncommit;')[0],'live dry-run body == migration body');}
const before=(await q("select pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure) d"))[0].d;
await db.exec('reset role;'+require('fs').readFileSync(OP,'utf8'));await assert.rejects(()=>db.exec('reset role;'+require('fs').readFileSync(OP,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await as(1);
const OPK=async(n,a,p)=>{await as(n);try{return await call('clinic_reception_open_pack',[live,a,p||{}]);}finally{await as(1);}};
// editor: head nursing (55); a nurse cannot edit; a patient-billable item is refused; amounts must be ordered
await assert.rejects(()=>OPK(51,'set',{item_id:GLV,small:0.1,medium:0.3,large:0.5}),/لرئيسة التمريض/);
await assert.rejects(()=>OPK(55,'set',{item_id:ANS}),/بيتحاسب عليه المريض/);
await assert.rejects(()=>OPK(55,'set',{item_id:GLV,small:0.5,medium:0.3,large:0.6}),/قليل ≤ متوسط ≤ كتير/);
await OPK(55,'set',{item_id:GLV,small:0.1,medium:0.3,large:0.5});
assert.equal((await OPK(55,'items')).find(x=>x.item_id===GLV).enabled,true);
let t=await P(51,'today');assert.deepEqual(t.items.find(x=>x.id===GLV).open_pack.small,0.1);assert.equal(t.items.find(x=>x.id===ANS).open_pack,null);
// 1) «كتير» = 0.5 from a new pack
const e1=await visit(dentist,dsvc);
await assert.rejects(()=>P(51,'execute',{order_id:e1.o,location_id:DENT,materials:[{item_id:GLV,pack_finished:false,level:'huge'}]}),/اختار الكمية/);
await P(51,'execute',{material_note:'عبوة مفتوحة',order_id:e1.o,location_id:DENT,materials:[{item_id:GLV,level:'large'},{item_id:ANS,quantity:1}]});
assert.deepEqual(await moves(e1.o),['ANS:sale:1','GLV:included:0.5'],'0.5 of a unit at cost; the other line unchanged');
t=await P(51,'today');assert.equal(Number(t.items.find(x=>x.id===GLV).open_pack.left[DENT]),0.5,'«فاضل تقريباً» 0.5');
// 2) 0.7 > what is left (0.5): 0.5 closes pack 1, 0.2 from pack 2
const e2=await visit(dentist,dsvc);await P(51,'execute',{material_note:'عبوة مفتوحة',order_id:e2.o,location_id:DENT,materials:[{item_id:GLV,fraction:0.7}]});
assert.deepEqual(await moves(e2.o),['GLV:included:0.7']);
let packs=await q("select used,close_kind from clinic_reception.open_packs where item_id=$1 order by opened_at",[GLV]);
assert.deepEqual(packs.map(x=>[Number(x.used),x.close_kind]),[[1,'used_up'],[0.2,null]],'split across two packs');
assert.equal((await q('select count(*)::int n from clinic_reception.open_pack_uses where order_id=$1',[e2.o]))[0].n,2);
// 3) «العبوة خلصت»: the 0.8 left goes to THIS patient, pack 2 closes, «قليل» 0.1 from pack 3
const e3=await visit(dentist,dsvc);await P(51,'execute',{material_note:'عبوة مفتوحة',order_id:e3.o,location_id:DENT,materials:[{item_id:GLV,pack_finished:true,level:'small'}]});
assert.deepEqual(await moves(e3.o),['GLV:included:0.9']);
assert.deepEqual((await q("select kind,quantity from clinic_reception.open_pack_uses where order_id=$1 order by kind",[e3.o])).map(x=>x.kind+':'+Number(x.quantity)),['remainder:0.8','use:0.1']);
assert.equal(Number((await q("select round(sum(-quantity),3) n from clinic_reception.movements where item_id=$1 and location_id=$2 and source_id = any($3::uuid[])",[GLV,DENT,[e1.o,e2.o,e3.o]]))[0].n),2.1,'0.5 + 0.7 + 0.9 left the dental store');
// 4) «اتبهدلت / انتهت»: closes the open pack with a reason (the nurse then files «تسجيل هالك» in the inventory)
const open3=(await q("select id from clinic_reception.open_packs where item_id=$1 and closed_at is null",[GLV]))[0].id;
await assert.rejects(()=>OPK(51,'close_waste',{pack_id:open3,reason:''}),/اكتب السبب/);
let w=await OPK(51,'close_waste',{pack_id:open3,reason:'وقعت على الأرض'});assert.equal(Number(w.left),0.9);
assert.equal((await q("select close_kind from clinic_reception.open_packs where id=$1",[open3]))[0].close_kind,'waste');
await assert.rejects(()=>OPK(51,'close_waste',{pack_id:open3,reason:'تاني'}),/مش مفتوحة/);
const L1=await OPK(55,'packs');assert.equal(L1.length,3);assert.equal(L1.filter(x=>x.close_kind==='waste').length,1);
await assert.rejects(()=>OPK(53,'packs'),/غير مسموح/,'reception-only refused');
// an enabled item that is NOT in the service's components: cost only, no «وافق المريض», nothing on the invoice
await OPK(55,'set',{item_id:CTN,small:0.1,medium:0.25,large:0.5});
const e5=await visit(dentist,dsvc);await P(51,'execute',{material_note:'عبوة مفتوحة',order_id:e5.o,location_id:DENT,materials:[{item_id:CTN,level:'medium'}]});
assert.deepEqual(await moves(e5.o),['CTN:included:0.25'],'at cost');assert.equal(await inv(e5.o),300,'nothing added to the invoice');
assert.equal((await q("select count(*)::int n from clinic_reception.orders o, jsonb_array_elements(o.snapshot->'bom') b where o.id=$1 and b->>'item_id'=$2 and (b->>'open_pack')::boolean",[e5.o,CTN]))[0].n,1,'flagged in the order components');
// a level on an item that is NOT enabled passes as an ordinary line (quantity rules unchanged)
await OPK(55,'set',{item_id:GLV,enabled:false,small:0.1,medium:0.3,large:0.5});
const e4=await visit(dentist,dsvc);await P(51,'execute',{material_note:'عبوة مفتوحة',order_id:e4.o,location_id:DENT,materials:[{item_id:GLV,quantity:2}]});assert.deepEqual(await moves(e4.o),['GLV:included:2']);
// exact rollback
await db.exec('reset role;'+require('fs').readFileSync(OPRB,'utf8'));await as(1);
assert.equal((await q("select pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure) d"))[0].d,before,'performer body restored exactly');
assert.equal((await q("select to_regclass('clinic_reception.open_packs') t"))[0].t,null);
await db.close();console.log('PASS «العبوة المفتوحة»: head nursing enables an item (billable refused, nurse cannot edit), the nurse list carries قليل/متوسط/كتير and what is left, كتير = 0.5 leaves the store at cost, a bigger portion splits across packs, «العبوة خلصت» = remainder for this patient + the next pack, «اتبهدلت» closes with a reason, disabled items unchanged, exact rollback');
}`;
const src=fnHead+scenario;const body='{'+src.slice(src.indexOf('{')+1,src.lastIndexOf('}'))+'}})().catch(e=>{console.error(e);process.exit(1);});';
const da=fs.readFileSync(path.join(__dirname,'doctor-assistant-nursing-sql.cjs'),'utf8');
const runner=da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g,'open-pack-run-');
const setupSrc=SRC.slice(0,SRC.indexOf('/* eslint-disable no-undef */'));
// rebuild the same «setup» the source test builds (it is a const computed at the top of that file)
const m=new Function('require','__dirname','fs','path','assert',setupSrc.replace("const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');",'')+';return setup;');
const setup=m(require,__dirname,fs,path,assert);
const file=path.join(require('os').tmpdir(),'open-pack-outer-'+process.pid+'.cjs');
fs.writeFileSync(file,setup.replace(/__dirname/g,JSON.stringify(__dirname))+'const body='+JSON.stringify(body)+';\n'+runner);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
