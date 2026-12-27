// ci:fast
// 20261219360000 «فاتورة صيدلية بسعر البيع» (owner 2026-12-19 «موافق نبني خصم الصيدلية»). PGlite on the reception pilot harness + the REAL
// inventory migrations (direct invoice 20261122270000, medicines 20261122300000, fixed price 20261127280000) + this file. Checks:
// (1) the live dry-run file runs here as written (body + rollback block verbatim; every check true; nothing kept);
// (2) pharmacy save: cost = sale × (1 − %) whatever the client sends, stock / supplier balance / posting = an ordinary invoice of that cost,
//     each item fixed at the pharmacy price per piece with the same ceiling (also a 'medicine' item), history + audit, figures kept per line;
// (3) the ceiling: a higher fixed price / a markup that would go above it is refused; lower allowed; a later pharmacy invoice moves both;
// (4) items without a ceiling and ordinary invoices behave exactly as before; validation; retry; permissions; grants;
// (5) re-run refused; rollback refused once a line exists; exact rollback on a fresh copy.
const scenario=require('./reception-management-pilot.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
const MIG_F='20261219360000_pharmacy_discount_invoice.sql',MIG=mig(MIG_F);
const RB=fs.readFileSync('supabase/rollbacks/20261219360000_pharmacy_discount_invoice.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/pharmacy-discount-live-rollback.sql','utf8');
const BASE=['20261017194115_inventory_patient_supply.sql','20261017182845_inventory_invoice_expiry_pricing.sql','20261017190930_inventory_standard_markup_batch_codes.sql',
  '20261122270000_inventory_supplies_flow.sql','20261122300000_medicines_pricing_discount.sql','20261127280000_inventory_fixed_sale_price.sql'];
const central='00000000-0000-4000-8000-000000000001';
async function fresh(){const x=await scenario(true),{b}=x;await b.owner('select 1');for(const f of BASE)await b.db.exec(mig(f));return b;}
async function run(){
  // the live file carries the body and the rollback block verbatim
  const body=MIG.split('copied verbatim into tests/pharmacy-discount-live-rollback.sql) >>>\n')[1].split('-- <<< body <<<')[0];
  assert.ok(LIVE.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
  const rbdo=RB.slice(RB.indexOf('do $$\n'),RB.indexOf('end $$;\n')+7);
  assert.ok(LIVE.includes('execute $rbq$'+rbdo+'$rbq$;'),'live file runs the rollback block verbatim');
  assert.ok(/rollback;\s*$/.test(LIVE));assert.ok(MIG.includes("perform public.ro_wall_attach()"),'new table → ro_wall line');

  const b=await fresh(),{db,as,call,owner,key}=b;
  // live-shaped bits the live file uses
  await db.exec(`do $$ begin if to_regclass('auth.users') is null then create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); end if; end $$;
    alter table public.admins add column if not exists user_id uuid; alter table public.admins add column if not exists email text;
    alter table public.admins alter column id set default gen_random_uuid();
    create or replace function public.my_admin_id() returns uuid language sql stable as $$select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),nullif(current_setting('test.admin',true),'')::uuid)$$;`);
  // data: a pharmacy supplier, 3 items (one 'medicine'), an untouched 4th item
  await as(1);
  const sup=await call('inventory_save_supplier',[null,'صيدلية الشفاء','','',true]);
  const A=await call('inventory_save_item',[null,'FRT','فورتاميند أقراص','أدوية','قرص',30,0,35,0]);
  const G=await call('inventory_save_item',[null,'GST','جاست-ريج شراب','أدوية','زجاجة',1,0,35,0]);
  const O=await call('inventory_save_item',[null,'AUG','أوجمنتين 1 جم','أدوية','قرص',14,0,35,0]);
  const Z=await call('inventory_save_item',[null,'ZZZ','صنف تاني','عام','قطعة',10,0,35,0]);
  await call('inventory_set_pricing_kind',[A,'medicine',null]);
  await owner("select set_config('test.admin','',false)");
  // (1) the live file
  const out=(await db.exec(LIVE)).find(r=>r.fields.some(f=>f.name==='chk')).rows;
  if(process.env.SHOW) console.table(out);
  for(const r of out) assert.equal(r.ok,true,r.chk+': '+r.detail);
  assert.ok(out.some(r=>r.chk==='999 all checks')&&out.length>=10,'all live checks ran');
  assert.equal((await owner(`select to_regprocedure('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)') p`))[0].p,null,'live file keeps nothing');

  // (2) applied for real
  await owner("select set_config('request.jwt.claim.sub','',false), set_config('request.jwt.claims','',false)");
  await db.exec(MIG);
  await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const today=new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});
  const item=async id=>(await owner('select pricing_kind,current_sale_price::float p,fixed_sale_price::float f,max_sale_price::float m,markup_percent::float mk from inventory_items where id=$1',[id]))[0];
  const z0=await item(Z);
  const line=(id,packs,upp,sp,pct,extra={})=>({item_id:id,quantity:packs*upp,package_cost:999,sale_package_price:sp,discount_percent:pct,lot_number:'L-'+id.slice(0,4),expiry_date:'2028-01-31',...extra});
  const inv={pharmacy:true,supplier_id:sup,location_id:central,reference:'PH-2291',invoice_date:today,document_url:'',token:key(),
    lines:[line(A,4,30,240,8),line(G,10,1,65,5),line(O,5,14,180,12)]};
  await as(1);
  const save=p=>call('inventory_direct_invoice',['save',p]);
  await assert.rejects(()=>save({...inv,token:key(),lines:[line(A,1,30,0,5)]}),/سعر البيع للعبوة/);
  await assert.rejects(()=>save({...inv,token:key(),lines:[line(A,1,30,100,100)]}),/نسبة الخصم/);
  await assert.rejects(()=>save({...inv,token:key(),lines:[line(A,1,30,100,-1)]}),/نسبة الخصم/);
  await assert.rejects(()=>save({...inv,token:key(),lines:[line(A,1,30,'abc',5)]}),/راجع سعر البيع/);
  const bal0=+(await owner('select clinic_finance.supplier_balance($1) v',[sup]))[0].v;
  const r=await save(inv);
  assert.equal(+r.total,883.2+617.5+792,'cost = sale × (1 − %), client 999 ignored');assert.equal(r.pharmacy,true);assert.equal(+r.sale_total,960+650+900);
  // the supplier is charged exactly what an ordinary invoice of these costs charges: Σ quantity × stored unit cost (2 decimals — the existing
  // receiving path; 158.40 / 14 = 11.31 → 791.70, so the account is 0.30 below the printed total, same as an ordinary invoice: reported)
  const mvsum=+(await owner(`select sum(m.quantity_delta*m.unit_cost)::float v from inventory_movements m join clinic_finance.supplier_receipts sr on m.reference_id=sr.order_id and m.created_at=sr.created_at where sr.id=$1`,[r.id]))[0].v;
  assert.equal(Math.round((+(await owner('select clinic_finance.supplier_balance($1) v',[sup]))[0].v-bal0)*100)/100,Math.round(mvsum*100)/100,'supplier owed = stock value');
  assert.equal(+(await owner('select inventory_location_balance($1,$2) q',[central,A]))[0].q,120);
  assert.equal(+(await owner(`select unit_cost::float c from inventory_movements where item_id=$1 and movement_type='receipt' order by created_at desc limit 1`,[A]))[0].c,7.36,'unit cost 220.80 / 30');
  const rep=await save(inv);assert.equal(rep.id,r.id);assert.equal(rep.repeat,true);
  assert.equal(+(await owner('select count(*) n from clinic_finance.pharmacy_invoice_lines'))[0].n,3,'figures kept once');
  assert.deepEqual((await owner(`select sale_package_price::float s,discount_percent::float d,package_cost::float c,unit_sale_price::float u,packs::float p from clinic_finance.pharmacy_invoice_lines where item_id=$1`,[O]))[0],{s:180,d:12,c:158.4,u:12.86,p:5});
  for(const [id,u] of [[A,8],[G,65],[O,12.86]]){const x=await item(id);assert.equal(x.pricing_kind,'fixed');assert.equal(x.p,u);assert.equal(x.f,u);assert.equal(x.m,u,'ceiling');}
  assert.ok(+(await owner(`select count(*) n from inventory_price_history where item_id=$1 and new_price=8`,[A]))[0].n>=1,'price history');
  assert.equal(+(await owner(`select count(*) n from inventory_audit_events where kind='pharmacy_price'`))[0].n,3,'audit');
  assert.deepEqual(await item(Z),z0,'an item outside the invoice is untouched');
  // the same cost through an ordinary invoice posts the same
  const r2=await save({supplier_id:sup,location_id:central,reference:'ORD-1',invoice_date:today,document_url:'',token:key(),lines:[{item_id:Z,quantity:20,package_cost:15,lot_number:'Z1',expiry_date:'2028-01-31'}]});
  assert.equal(+r2.total,30);assert.equal(r2.pharmacy,undefined,'ordinary invoice unchanged');
  assert.equal((await item(Z)).m,null,'ordinary invoice sets no ceiling');
  const r3=await save({supplier_id:sup,location_id:central,reference:'ORD-2',invoice_date:today,document_url:'',token:key(),lines:[{item_id:G,quantity:10,package_cost:61.75,lot_number:'G2',expiry_date:'2028-01-31'}]});
  const r4=await save({...inv,reference:'PH-2292',token:key(),lines:[line(G,10,1,65,5)]});
  assert.equal(+r3.total,+r4.total);
  const mv=async ref=>(await owner(`select m.quantity_delta::float q,m.unit_cost::float c from inventory_movements m join clinic_finance.supplier_receipts sr on m.reference_id=sr.order_id and m.created_at=sr.created_at where sr.reference=$1`,[ref]));
  assert.deepEqual(await mv('ORD-2'),await mv('PH-2292'),'same stock movement as the ordinary invoice');
  const per=async ref=>(await owner(`select l.account,sum(l.debit)::float d,sum(l.credit)::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id
     where e.source_id in (select m.id from inventory_movements m join clinic_finance.supplier_receipts sr on m.reference_id=sr.order_id and m.created_at=sr.created_at where sr.reference=$1)
        or e.source_id in (select id from clinic_finance.supplier_receipts where reference=$1) group by l.account order by 1`,[ref]));
  assert.deepEqual(await per('PH-2292'),await per('ORD-2'),'same posting as the ordinary invoice');
  // (3) the ceiling
  await assert.rejects(()=>call('inventory_set_fixed_price',[A,8.01]),/سعر الصيدلية/);
  await call('inventory_set_fixed_price',[A,7.5]);assert.equal((await item(A)).p,7.5);
  await assert.rejects(()=>call('inventory_set_pricing_kind',[G,'supply',500]),/سعر الصيدلية/,'a markup above the pharmacy price is refused');
  const r5=await save({...inv,reference:'PH-2293',token:key(),lines:[line(G,2,1,70,5)]});assert.ok(r5.id);
  assert.deepEqual([(await item(G)).p,(await item(G)).m],[70,70],'a new pharmacy invoice moves price and ceiling together');
  // permissions
  for(const n of [2,4]){await as(n);await assert.rejects(()=>save({...inv,token:key()}),/مسؤول المخزن الرئيسي|صلاحية/);}
  await owner('select 1');
  for(const f of ['public.inventory_direct_invoice(text,jsonb)'])assert.equal((await owner("select has_function_privilege('anon',$1,'execute') y",[f]))[0].y,false);
  for(const f of ['clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)','public.inventory_max_sale_price_guard()'])assert.equal((await owner("select has_function_privilege('authenticated',$1,'execute') y",[f]))[0].y,false,f);
  assert.equal((await owner("select has_table_privilege('authenticated','clinic_finance.pharmacy_invoice_lines','select') y"))[0].y,false);
  const unb=await owner('select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id group by e.id having sum(l.debit)<>sum(l.credit)');assert.equal(unb.length,0);
  // (5) rollback refused once a line exists; exact on a fresh copy
  await assert.rejects(()=>db.exec(RB),/فيه فواتير صيدلية/);await db.exec('rollback');
  await db.close();
  const c=await fresh(),d2=c.db;
  const snap=async()=>(await c.owner(`select pg_get_functiondef('public.inventory_direct_invoice(text,jsonb)'::regprocedure) f,
      (select string_agg(attname,',' order by attnum) from pg_attribute where attrelid='public.inventory_items'::regclass and attnum>0 and not attisdropped) cols,
      (select string_agg(tgname,',' order by tgname) from pg_trigger where tgrelid='public.inventory_items'::regclass) trg,
      to_regclass('clinic_finance.pharmacy_invoice_lines')::text t,
      (select proacl::text from pg_proc where oid='public.inventory_direct_invoice(text,jsonb)'::regprocedure) g`))[0];
  const s0=await snap();await d2.exec(MIG);assert.notDeepEqual(await snap(),s0);await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback');
  await d2.exec(MIG);await d2.close();
  console.log('pharmacy-discount-sql: OK');
}
run().then(()=>process.exit(0),e=>{console.error(e);process.exit(1);});
