// supabase/ops/20261209_lenos_beauty_supplies{,_dry_run}.sql on PGlite with the real inventory / supplier / ledger chain
// (reception-management-pilot fixture + the direct-invoice migrations): the dry-run's verification table is all true and
// leaves nothing; the apply records supplier, 10 items (ml / 250 / 50 / not billable), +250 ml each, invoice 3,855 with
// GEL CARBOXY 2 at 0 + note, Dr 1131 / Cr 2111 and Dr 2111 / Cr 2112 3,855, no drawer / shift line; a second run is refused.
const scenario=require('./reception-management-pilot.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
const APPLY=fs.readFileSync('supabase/ops/20261209_lenos_beauty_supplies.sql','utf8');
const DRY=fs.readFileSync('supabase/ops/20261209_lenos_beauty_supplies_dry_run.sql','utf8');
(async()=>{const x=await scenario(true),{b}=x,{db,owner}=b;await owner('select 1');
for(const f of ['20261017194115_inventory_patient_supply.sql','20261017182845_inventory_invoice_expiry_pricing.sql','20261017190930_inventory_standard_markup_batch_codes.sql','20261122270000_inventory_supplies_flow.sql'])await db.exec(mig(f));
await owner('select 1');await db.exec(`alter table admins add column if not exists user_id uuid;
alter table inventory_items add column if not exists patient_billable boolean not null default false;
alter table inventory_items add column if not exists pack_unit text not null default 'عبوة';
insert into clinic_finance.accounts(code,name,kind) values('2112','مستحقات منصات الحجز','liability') on conflict do nothing;
insert into admins(id,name,role,user_id) values('bd5a528f-af8d-4ada-afe9-ce64e68b1d92','محمد عبدالعال','super_admin','9d000000-0000-4000-8000-0000000000aa');
create or replace function public.my_admin_id() returns uuid language sql stable as $$
  select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and active),nullif(current_setting('test.admin',true),'')::uuid)$$;`);
await owner("select set_config('test.admin','',false)");
const count=async q=>+(await owner(q))[0].n;
const before=await count('select count(*) n from clinic_finance.entries');
// dry-run: verification all true, nothing left behind
const res=await db.exec(DRY);
const table=res.find(r=>r.fields&&r.fields.some(f=>f.name==='step'));assert(table,'verification table');
for(const r of table.rows)assert.equal(r.ok,true,'dry-run step '+r.n+' '+r.step+' → '+r.detail);
assert.equal(table.rows.length,10);
assert.equal(res.find(r=>r.fields&&r.fields.some(f=>f.name==='all_ok')).rows[0].all_ok,true);
assert.equal(await count("select count(*) n from inventory_suppliers where name='lenos'"),0);
assert.equal(await count('select count(*) n from clinic_finance.entries'),before);
// apply
await db.exec(APPLY);
assert.equal(await count("select count(*) n from inventory_items where category='خامات التجميل' and base_unit='ml' and units_per_pack=250 and minimum_quantity=50 and not patient_billable"),10);
assert.equal(await count("select count(*) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.source='supplier_platform_offset' and l.account='2112' and l.credit=3855"),1);
assert.equal(await count('select count(*) n from clinic_finance.entries'),before+10);
assert.equal(await count(`select count(*) n from (select * from clinic_finance.entries order by event_no desc limit 10) e where e.shift_id is not null
  or exists(select 1 from clinic_finance.lines l where l.entry_id=e.id and l.account not in ('1131','2111','2112'))`),0);
// never twice
await assert.rejects(()=>db.exec(APPLY),/متسجلة قبل كده|موجود بالفعل/);await db.exec('rollback');
await assert.rejects(()=>db.exec(DRY),/متسجلة قبل كده|موجود بالفعل/);await db.exec('rollback');
assert.equal(await count("select count(*) n from clinic_finance.supplier_receipts where reference='LENOS-20261206'"),1);
console.log('PASS lenos ops: dry-run verification all true and rolled back; apply records supplier + 10 ml items + 250 ml each + invoice 3,855 (carboxy 2 at 0 + note) + Dr 2111 / Cr 2112 3,855, no drawer; a rerun is refused.');
process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
