// ci:fast
// 20270103430000 «مراجعة إيصال الفيزا من الصورة»: the long number and the machine's facts on the photo and the payment; the same receipt (either
// number) refused; the amount must match the photo; another day needs a reason; photos without details save as before; exact rollback; and the
// WHOLE live dry-run file as written. Reuses the live reception setup of tests/reception-bridge.cjs. Invented numbers only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),os=require('os');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8'),cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const R=path.join(__dirname,'..'),rd=f=>fs.readFileSync(path.join(R,f),'utf8'),btw=(s,a,b)=>s.split(a)[1].split(b)[0];
const M=rd('supabase/migrations/20270103430000_receipt_photo_check.sql'),RB=rd('supabase/rollbacks/20270103430000_receipt_photo_check.rollback.sql'),LV=rd('tests/receipt-photo-check-live-rollback.sql');
assert.equal(btw(LV,'-- >>> body >>>\n','\n-- <<< body <<<'),btw(M,'-- >>> body >>>\n','\n-- <<< body <<<'),'live body == migration body');
assert.equal(btw(LV,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),btw(RB,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),'live rollback == rollback file');assert.match(LV.trim(),/rollback;$/);
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=`
const {M,RB,LV,P}=globalThis.__rc;const q=(s,a)=>owner(s,a),one=async(s,a)=>(await q(s,a))[0];
await db.exec('reset role');await db.exec("create schema if not exists storage;create table if not exists storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);create table if not exists storage.objects(bucket_id text,name text);alter table storage.objects enable row level security;");
await db.exec(P);await db.exec("create or replace function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$b$;");
const defs=async()=>JSON.stringify(await q("select p.oid::regprocedure::text f,md5(pg_get_functiondef(p.oid)) h from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance') and p.prokind='f' order by 1"));
const cols=async()=>JSON.stringify(await q("select table_name,column_name from information_schema.columns where table_schema='clinic_reception' order by 1,2"));
const d0=await defs(),c0=await cols();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
// off: nothing stored, nothing refused, «used» says nothing; opened for one named cashier, never by silence
await as(1);assert.equal((await call('clinic_reception_receipt_check',[live])).on,false);
{const p=live+'/'+id(1)+'/off.jpg';await call('clinic_reception_payment_proof',[live,'OFF-1',p]);assert.deepEqual(await call('clinic_reception_receipt_details',[live,p,JSON.stringify({status:'failed',amount:5})]),{off:true});await as(1);await cmd(live,'collect',{patient_id:pat,amount:6,method:'pos',reference:'OFF-1',shift_id:shift});assert.equal((await one("select receipt_details d from clinic_reception.payments where reference='OFF-1'")).d,null);await as(1);assert.equal(await call('clinic_reception_receipt_used',[live,'OFF-1',null]),null);}
await assert.rejects(()=>call('clinic_reception_receipt_check',[live,'set',JSON.stringify({on:true})]),/الكل|سوبر/);await q("update clinic_reception.receipt_check_settings set is_on=true,only_users=array[$1::uuid]",[id(1)]);await as(1);assert.equal((await call('clinic_reception_receipt_check',[live])).on,true);await as(3);assert.equal((await call('clinic_reception_receipt_check',[live])).on,false);await q('update clinic_reception.receipt_check_settings set only_users=null');
const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());let n=0;
const photo=async(ref,details)=>{const p=live+'/'+id(1)+'/s'+(++n)+'.jpg';await as(1);await call('clinic_reception_payment_proof',[live,ref,p]);if(details){await as(1);await call('clinic_reception_receipt_details',[live,p,JSON.stringify(details)]);}return p;};
const F=x=>Object.assign({source:'photo',long:'70010020030040050060',device:'1000200030',day:today,time:'14:05',status:'ok',service:'ok',amount:30,fee:0},x);
const pay=async(ref,amount,method='pos')=>{await as(1);return cmd(live,'collect',{patient_id:pat,amount,method,reference:ref,shift_id:method==='pos'?shift:null});};
const used=async(r,l)=>{await as(1);return call('clinic_reception_receipt_used',[live,r,l]);};
const count=async()=>+(await one('select count(*) n from clinic_reception.payments where workspace_id=$1',[live])).n;
// saved with both numbers; unknown keys (a card number) are dropped
assert.equal(await used('10203040506','70010020030040050060'),null);
const p1=await photo('10203040506',F({card:'4111111111111111',reason:'  '}));const n0=await count();
await assert.rejects(()=>pay('10203040506',31),/الإيصال فيه 30\\.00 ج\\.م والمطلوب 31\\.00/);assert.equal(await count(),n0,'nothing recorded');
await pay('10203040506',30);let r=await one("select reference,proof_path,receipt_details d from clinic_reception.payments where reference='10203040506'");
assert.equal(r.proof_path,p1);assert.deepEqual(r.d,{source:'photo',long:'70010020030040050060',device:'1000200030',day:today,time:'14:05',status:'ok',service:'ok',amount:30,fee:0});
await as(1);const seen=(await snap(live)).payments.find(x=>x.reference==='10203040506');assert.equal(seen.receipt_details.long,'70010020030040050060','the payments list carries the details');
// the same receipt again: by the main number, by the long one, and by the long one typed as the main number
for(const [a,b] of [['10203040506',null],['99','70010020030040050060'],['70010020030040050060',null]]){const u=await used(a,b);assert.equal(u.at,today);assert(u.receipt_no);}
await assert.rejects(()=>photo('10203040999',F({amount:40})),/الإيصال ده متسجل قبل كده: \\d\\d\\/\\d\\d\\/\\d{4}/);
await photo('70010020030040050060');await assert.rejects(()=>pay('70010020030040050060',41),/متسجل قبل كده|مستخدم بالفعل/);
// an older payment that carries the long number as its reference (what the screen used to fill)
await photo('70010020030040050077');await pay('70010020030040050077',42);assert(await used('5','70010020030040050077'));await assert.rejects(()=>photo('10203040777',F({long:'70010020030040050077',amount:43})),/متسجل قبل كده/);
// two cashiers at the same second: the index stops the second one
await assert.rejects(()=>q("insert into clinic_reception.payments(workspace_id,patient_id,method,amount,reference,created_by,proof_path,receipt_details) values($1,$2,'pos',5,'X-1',$3,'p',$4)",[live,pat,id(1),JSON.stringify({long:'70010020030040050060'})]),/reception_payment_receipt_long/);
// refused facts
for(const [x,re] of [[{status:'failed'},/العملية مش ناجحة/],[{service:'other'},/مش إيصال دفع بالكارت/],[{day:'2020-01-01'},/من يوم تاني/]])await assert.rejects(()=>photo('10203040600',F({long:'70010020030040050088',...x})),re);
await photo('10203040601',F({long:'70010020030040050088',day:'2020-01-01',reason:'الشبكة كانت واقعة',amount:44}));await pay('10203040601',44);assert.equal((await one("select receipt_details->>'reason' x from clinic_reception.payments where reference='10203040601'")).x,'الشبكة كانت واقعة');
// after midnight the working day is still yesterday's: a receipt of either day needs no reason
{const bd=(await one('select clinic_reception.business_day(now())::text d')).d;await photo('10203040605',F({long:'70010020030040050099',day:bd,amount:48}));await pay('10203040605',48);}
// doubtful values never enter: a 16-digit number is not kept as the long number, an unclear amount does not stop the save
await photo('10203040602',F({long:'4111111111111111',device:'abc',amount:null,day:null,time:'99:99',status:'unclear'}));await pay('10203040602',45);
assert.deepEqual((await one("select receipt_details d from clinic_reception.payments where reference='10203040602'")).d,{source:'photo',status:'unclear',service:'ok',fee:0});
// without details, InstaPay and cash: as before
await photo('10203040603');await pay('10203040603',46);assert.equal((await one("select receipt_details d from clinic_reception.payments where reference='10203040603'")).d,null);
await photo('IP-1-21-12');await pay('IP-1-21-12',47,'instapay');
// someone else's photo, a used photo, no «تحصيل»
await as(3);await assert.rejects(()=>call('clinic_reception_receipt_details',[live,p1,JSON.stringify(F())]),/صورة الإيصال مش موجودة/);await as(1);await assert.rejects(()=>call('clinic_reception_receipt_details',[live,p1,JSON.stringify(F())]),/صورة الإيصال مش موجودة/);
await as(4);await assert.rejects(()=>call('clinic_reception_receipt_used',[live,'1',null]));
await db.exec('reset role');assert.equal((await one("select has_function_privilege('anon','public.clinic_reception_receipt_details(uuid,text,jsonb)','execute') x")).x,false);
// rollback: everything back; the payments stay
const kept=await count();await db.exec('reset role');await db.exec(RB);assert.equal(await defs(),d0);assert.equal(await cols(),c0);assert.equal(await count(),kept);
// the live file, signed in by the jwt claim like live
await db.exec("reset role;create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);alter table public.admins alter column id set default gen_random_uuid();alter table public.admins add column if not exists email text;alter table public.admins add column if not exists name text");
await db.exec("reset role;alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists active boolean default true;update public.admins set user_id=id where user_id is null;select set_config('test.admin','',false)");
await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$select coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),nullif(current_setting('test.admin',true),''))::uuid$f$");
const d1=await defs();await db.exec('reset role');const rows=(await db.exec(LV)).filter(z=>z.rows&&z.rows.length&&'step' in z.rows[0]).pop().rows;
assert.equal(rows.filter(z=>!z.ok).length,0,JSON.stringify(rows,null,1));assert.equal(rows.length,19,'every live step ran');assert.equal(await defs(),d1);assert.equal(await count(),kept,'the live file leaves nothing');
await db.close();console.log('PASS receipt photo check: both numbers kept, duplicates by either number, amount / day / status / service, doubtful values dropped, as before without details, rollback, live dry-run ('+rows.length+' steps)');})().catch(e=>{console.error(e);process.exit(1);});`;
globalThis.__rc={M,RB,LV,P:rd('supabase/migrations/20261119030000_reception_invoice_receipt_numbers.sql')};
const file=path.join(os.tmpdir(),'receipt-photo-run-'+process.pid+'.cjs');fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
