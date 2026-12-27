// ci:fast
// 20261218250000 D1 — a lowered doctor payout keeps the rest payable (finance audit 2026-12-18 #7). PGlite over stand-ins of the live
// tables (doctor_payouts / doctor_payout_invoices / desk_payout_rx / both invoice tables / audit): at approval the links are fitted to the
// gross like «صرف جزئي» — accounting invoices whole first, then reception cases by date, the last reception case cut, the rest unlinked
// (payable again); an unreachable amount refuses the approval (hint desk_payout_split, nothing changed); links = gross untouched;
// rejection untouched. Live dry-run body / rollback block == the files, and the live check block runs here. Exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261218250000_desk_payout_fit.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218250000_desk_payout_fit.rollback.sql','utf8');
const L=fs.readFileSync('tests/desk-payout-fit-live-rollback.sql','utf8');
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),rows=async(s,p)=>(await q(s,p)).rows;
 try{
  await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;
   create table public.admins(id uuid primary key,active boolean default true,created_at timestamptz default now());insert into public.admins values('${U(1)}');
   create function public.my_admin_id() returns uuid language sql stable as $$select '${U(1)}'::uuid$$;
   create table clinic_finance.invoices(id uuid primary key,created_at timestamptz);
   create table clinic_reception.invoices(id uuid primary key,created_at timestamptz);
   -- the live columns (20261017010341 + 20261210140000): every NOT NULL as live; branch_id NOT NULL with NO default (live has none)
   create table clinic_finance.doctor_payouts(id uuid primary key,doctor_key text not null,gross numeric(14,2) not null check(gross>0),
     withheld numeric(14,2) not null default 0 check(withheld>=0 and withheld<=gross),method text not null default 'bank' check(method in ('cash','bank')),shift_id uuid,
     reference text not null unique,period_from date not null default current_date,period_to date not null default current_date,payload jsonb not null default '{}',
     created_by uuid not null default '${U(1)}',token uuid not null default gen_random_uuid(),created_at timestamptz not null default now(),
     status text not null default 'pending' check(status in ('pending','approved','rejected')),reviewed_by uuid,reviewed_at timestamptz,review_note text,
     branch_id uuid not null,unique(created_by,token),check(period_from<=period_to));
   create function public.default_branch_id() returns uuid language sql stable as $$select '${U(9)}'::uuid$$;
   create table clinic_finance.doctor_payout_invoices(payout_id uuid not null references clinic_finance.doctor_payouts(id),invoice_id uuid not null references clinic_finance.invoices(id),
     doctor_key text not null,fee numeric(14,2) not null check(fee>0),created_at timestamptz not null default now(),primary key(payout_id,invoice_id));
   create table clinic_finance.desk_payout_rx(payout_id uuid not null references clinic_finance.doctor_payouts(id),rx_invoice_id uuid not null references clinic_reception.invoices(id),
     doctor_key text not null,fee numeric(14,2) not null check(fee>0),created_at timestamptz not null default now(),primary key(payout_id,rx_invoice_id));
   create table clinic_finance.audit(id bigserial primary key,actor uuid,action text,entity_id uuid,detail jsonb,at timestamptz default now());
   create function clinic_finance.doctor_balance(p text,b uuid[]) returns numeric language sql stable as $$select 1000::numeric$$;
   insert into clinic_finance.invoices values('${U(11)}','2026-12-01'),('${U(12)}','2026-12-02');
   insert into clinic_reception.invoices values('${U(21)}','2026-12-04'),('${U(22)}','2026-12-03');`);
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  let n=0;
  const mk=async(gross,links,status='pending')=>{const id=U(100+(++n));
   await q("insert into clinic_finance.doctor_payouts(id,doctor_key,branch_id,status,gross,reference) values($1,'EMP-1',$2,$3,$4,$5)",[id,U(9),status,gross,'P-'+n]);
   for(const [k,inv,fee] of links)await q(k==='fin'?'insert into clinic_finance.doctor_payout_invoices(payout_id,invoice_id,doctor_key,fee) values($1,$2,\'EMP-1\',$3)':'insert into clinic_finance.desk_payout_rx(payout_id,rx_invoice_id,doctor_key,fee) values($1,$2,\'EMP-1\',$3)',[id,inv,fee]);
   return id;};
  const links=async id=>(await rows("select 'fin' k,invoice_id i,fee::float f from clinic_finance.doctor_payout_invoices where payout_id=$1 union all select 'rx',rx_invoice_id,fee::float from clinic_finance.desk_payout_rx where payout_id=$1 order by 1,2",[id])).map(r=>[r.k,r.i,r.f]);
  const approve=id=>q("update clinic_finance.doctor_payouts set status='approved' where id=$1",[id]);
  const ALL=[['fin',U(11),100],['fin',U(12),50],['rx',U(21),40],['rx',U(22),30]];   // rx 22 is OLDER (12-03) than rx 21 (12-04)
  // A 150: both accounting invoices whole, both reception cases unlinked
  let p=await mk(150,ALL);await approve(p);assert.deepEqual(await links(p),[['fin',U(11),100],['fin',U(12),50]]);
  let a=(await rows("select detail from clinic_finance.audit where action='desk_payout_fit' and entity_id=$1",[p]))[0].detail;
  assert.equal(+a.linked,220);assert.equal(a.unlinked.length,2);assert.equal(a.cut.length,0);
  // B 160: the older reception case is cut to 10, the newer unlinked
  p=await mk(160,ALL);await approve(p);assert.deepEqual(await links(p),[['fin',U(11),100],['fin',U(12),50],['rx',U(22),10]]);
  // C 120: the 50 invoice does not fit whole → unlinked (payable again); the older reception case covers 20
  p=await mk(120,ALL);await approve(p);assert.deepEqual(await links(p),[['fin',U(11),100],['rx',U(22),20]]);
  // D accounting only, 70 cannot be reached whole → refused, nothing changed
  p=await mk(70,[['fin',U(11),100],['fin',U(12),50]]);
  let hint=null;try{await approve(p);}catch(e){hint=e.hint;assert.match(e.message,/مينفعش يتقسم/);}
  assert.equal(hint,'desk_payout_split');assert.deepEqual(await links(p),[['fin',U(11),100],['fin',U(12),50]]);
  assert.equal((await rows('select status from clinic_finance.doctor_payouts where id=$1',[p]))[0].status,'pending');
  // E links = gross → untouched, no audit · F rejected → untouched · G no links (from balance) → untouched
  p=await mk(220,ALL);await approve(p);assert.equal((await links(p)).length,4);assert.equal((await rows("select 1 from clinic_finance.audit where entity_id=$1",[p])).length,0);
  p=await mk(10,ALL);await q("update clinic_finance.doctor_payouts set status='rejected' where id=$1",[p]);assert.equal((await links(p)).length,4);
  p=await mk(10,[]);await approve(p);assert.equal((await rows('select status from clinic_finance.doctor_payouts where id=$1',[p]))[0].status,'approved');
  // grants
  assert.equal((await rows("select has_function_privilege('authenticated','clinic_finance.desk_payout_fit()','execute') g"))[0].g,false);
  // ---- the LIVE dry-run check block, unchanged, before the apply
  // stand-in of the live branch balance gate (aa_payout_branch): the throwaway doctor has no balance → it would refuse every approval
  await db.exec(`create function clinic_finance.payout_gate_stub() returns trigger language plpgsql as $g$begin
    if new.status='approved' and old.status is distinct from 'approved' and new.doctor_key like 'DRYRUN-DOC-%' then raise exception 'رصيد الطبيب في الفرع ده أقل من مبلغ الصرف';end if;return new;end$g$;
    create trigger aa_payout_branch before update on clinic_finance.doctor_payouts for each row execute function clinic_finance.payout_gate_stub();`);
  await db.exec(RB);
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const r of out)assert.equal(r.ok,true,r.step+' — '+r.detail);
  assert.deepEqual(out.map(r=>r.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(out));
  assert.match(out[1].step,/links 0.09/,'step 02 really built the fixture');
  // as live may be: no accounting invoice at all → the block still builds its fixture (reception cases only) and runs 03-05
  const res2=await db.exec('begin;delete from clinic_finance.doctor_payout_invoices;delete from clinic_finance.invoices;'+L.replace(/^begin;\n/m,'').replace(/\nrollback;\s*$/,'\n'));
  const out2=res2[res2.length-1].rows;await db.exec('rollback');
  for(const r of out2)assert.equal(r.ok,true,'(no accounting invoices) '+r.step+' — '+r.detail);
  assert.deepEqual(out2.map(r=>r.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(out2));
  assert.match(out2[1].step,/links 0.04, no accounting invoice/);
  assert.equal((await rows("select tgenabled from pg_trigger where tgname='aa_payout_branch'"))[0].tgenabled,'O','balance gate back on after the dry-run block');
  await db.exec('drop trigger aa_payout_branch on clinic_finance.doctor_payouts');
  // ---- exact rollback
  const st=async()=>(await rows("select (select count(*) from pg_trigger where tgname='ab_desk_payout_fit')::int t, to_regprocedure('clinic_finance.desk_payout_fit()') is not null f"))[0];
  assert.deepEqual(await st(),{t:0,f:false});await db.exec(M);assert.deepEqual(await st(),{t:1,f:true});await db.exec(RB);assert.deepEqual(await st(),{t:0,f:false});
  console.log('PASS desk payout fit (D1): a lowered payout is fitted at approval like «صرف جزئي» (accounting whole first, reception by date, last case cut, the rest unlinked and payable), unreachable amount refused (desk_payout_split) with nothing changed, equal links / rejected / no links untouched, live check block runs, exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
