// supabase/ops/20261209_lenos_beauty_supplies{,_dry_run}.sql on PGlite with the real inventory / supplier / ledger chain
// (reception-management-pilot fixture + the direct-invoice migrations), run twice: WITHOUT and WITH the card migration
// 20261209400000 (its auto trigger must stay silent). The dry-run's verification table is all true and leaves nothing; the apply
// records supplier, 10 items (ml / 250 / 50 / not billable), +250 ml each, invoice 3,855 (GEL CARBOXY 2 at 0 + note), all 250 ml
// issued as service consumption in Dr. Khuloud's name (Dr 5123 / Cr 1131 3,855, balances 0, no request / alert), Dr 2111 / Cr 2112
// 3,855, no drawer / shift line; a second run is refused.
const scenario=require('./reception-management-pilot.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
const APPLY=fs.readFileSync('supabase/ops/20261209_lenos_beauty_supplies.sql','utf8');
const DRY=fs.readFileSync('supabase/ops/20261209_lenos_beauty_supplies_dry_run.sql','utf8');
async function run(withCard){const x=await scenario(true),{b}=x,{db,owner}=b;const ex=async q=>{await db.exec('reset role');return db.exec(q);};
for(const f of ['20261017194115_inventory_patient_supply.sql','20261017182845_inventory_invoice_expiry_pricing.sql','20261017190930_inventory_standard_markup_batch_codes.sql','20261122270000_inventory_supplies_flow.sql'])await ex(mig(f));
await ex(`alter table admins add column if not exists user_id uuid;
alter table inventory_items add column if not exists patient_billable boolean not null default false;
alter table inventory_items add column if not exists pack_unit text not null default 'عبوة';
alter table inventory_requests add column if not exists staff_supply boolean not null default false;
insert into clinic_finance.accounts(code,name,kind) values('2112','مستحقات منصات الحجز','liability') on conflict do nothing;
insert into admins(id,name,role,user_id) values('bd5a528f-af8d-4ada-afe9-ce64e68b1d92','محمد عبدالعال','super_admin','9d000000-0000-4000-8000-0000000000aa'),
  ('350078a9-50c6-48cf-878b-b7bbc8d4f979','د. خلود شلتوت','sono_doctor','9d000000-0000-4000-8000-0000000000bb');
create or replace function public.my_admin_id() returns uuid language sql stable as $$
  select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and active),nullif(current_setting('test.admin',true),'')::uuid)$$;`);
if(withCard){await ex(`create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,read_at timestamptz not null default now(),primary key(admin_id,notice_key));
create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $f$select jsonb_build_object('notices','[]'::jsonb,'unread',0,'limited',false)$f$;`);
  await ex(mig('20261209400000_beauty_supplies_card.sql'));assert.equal(+(await owner("select count(*) n from pg_trigger where tgname='zz_beauty_supplies_auto'"))[0].n,1);}
await owner("select set_config('test.admin','',false)");
const count=async q=>+(await owner(q))[0].n;
const before=await count('select count(*) n from clinic_finance.entries');
const res=await ex(DRY);
const table=res.find(r=>r.fields&&r.fields.some(f=>f.name==='step'));assert(table,'verification table');
for(const r of table.rows)assert.equal(r.ok,true,(withCard?'[card] ':'')+'dry-run step '+r.n+' '+r.step+' → '+r.detail);
assert.equal(table.rows.length,15);
assert.equal(res.find(r=>r.fields&&r.fields.some(f=>f.name==='all_ok')).rows[0].all_ok,true);
assert.equal(await count("select count(*) n from inventory_suppliers where name='lenos'"),0);
assert.equal(await count('select count(*) n from clinic_finance.entries'),before);
await ex(APPLY);
assert.equal(await count("select count(*) n from inventory_items where category='خامات التجميل' and base_unit='ml' and units_per_pack=250 and minimum_quantity=50 and not patient_billable and inventory_on_hand(id)=0"),10);
assert.equal(await count("select count(*) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.source='supplier_platform_offset' and l.account='2112' and l.credit=3855"),1);
assert.equal(await count('select count(*) n from clinic_finance.entries'),before+19,'9 receipts + 9 usages (carboxy 2 = 0) + 1 offset');
assert.equal(await count(`select count(*) n from (select * from clinic_finance.entries order by event_no desc limit 19) e where e.shift_id is not null
  or exists(select 1 from clinic_finance.lines l where l.entry_id=e.id and l.account not in ('1131','2111','2112','5123'))`),0);
assert.equal(await count("select coalesce(sum(l.debit),0) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.source='inventory_usage' and l.account='5123'"),3855);
assert.equal(await count("select count(*) n from inventory_alerts a join inventory_items i on i.id=a.item_id where i.category='خامات التجميل'"),0);
assert.equal(await count("select count(*) n from inventory_requests r join inventory_request_lines l on l.request_id=r.id join inventory_items i on i.id=l.item_id where i.category='خامات التجميل' and r.status<>'completed'"),0);
if(withCard)assert.equal(await count('select count(*) n from beauty_supply_notices'),0);
await assert.rejects(()=>ex(APPLY),/متسجلة قبل كده|موجود بالفعل/);await db.exec('rollback');
await assert.rejects(()=>ex(DRY),/متسجلة قبل كده|موجود بالفعل/);await db.exec('rollback');
assert.equal(await count("select count(*) n from clinic_finance.supplier_receipts where reference='LENOS-20261206'"),1);}
(async()=>{await run(false);await run(true);
console.log('PASS lenos ops (without and with the card migration): dry-run 15 checks true and rolled back; apply = supplier + 10 ml items + invoice 3,855 (carboxy 2 at 0 + note) + all 250 ml issued as service consumption in Dr. Khuloud\'s name (5123 3,855, balances 0, no request / alert / notice) + Dr 2111 / Cr 2112 3,855, no drawer; a rerun is refused.');
process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
