// ci:fast
// 20270103220000: the reception reads an item's price and cost from the store (PGlite). The REAL functions and price triggers of both sides are cut from their migrations:
// sync_stock + the no-lot layer, mirror_stock, consume, catalog_operation, the purchase receipt, markup / medicine / fixed / ceiling / zero-price / rounding triggers.
//   before: bought at 100 then 200 without a lot, the reception still sells at 125 with a cost of 100 (this part fails if the fault is not there);
//   after: the same price and cost in both places, with and without lots; fixed price; medicine; ceiling; rounding; zero refused; a typed price stands; a sale before
//   and after a receipt, in either order; what is charged is not repriced; nothing changed = nothing written; the owner's list = what really changes; exact rollback; live file.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),R=f=>fs.readFileSync(f,'utf8'),M=n=>R('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n+'_')));
const N='20270103220000_stock_price_one_source',MIG=R(`supabase/migrations/${N}.sql`),RB=R(`supabase/rollbacks/${N}.rollback.sql`),LIVE=R('tests/stock-price-one-source-live-rollback.sql'),LIST=R('supabase/ops/20270103_item_price_change.READONLY.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0],lpart=k=>LIVE.split(`-- >>> BEGIN ${k} body (verbatim, without begin/commit) <<<\n`)[1].split(`\n-- >>> END ${k} body <<<`)[0];
assert.equal(lpart('migration'),part(MIG,'body'));assert.equal(lpart('rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
const kinds=LIST.split('begin transaction read only;\n')[1].split("\nselect 'TOTAL' code")[0];assert(LIVE.includes(kinds),'the live file uses the same list');assert.match(LIST.trim(),/rollback;$/);
const SPR=M('20261228180000');
// a later file that changes a price trigger of the reception items has to look at «write only what changes» too
for(const f of fs.readdirSync('supabase/migrations').filter(f=>f.endsWith('.sql')&&f>'20261227150000'&&!f.startsWith(N))){const s=R('supabase/migrations/'+f);if(/function\s+clinic_reception\.(?:fixed_price_guard|price_keep_reception|price_round_reception|round_item_price)\b|create trigger[^;]*\son\s+clinic_reception\.items\b/i.test(s.replace(/--.*$/gm,'')))assert.match(s,/store-price-checked/,f+': check clinic_reception.items_from_store and write «-- store-price-checked»');}
const cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);const j=s.indexOf(b,i);assert(j>i,b);return s.slice(i,j+b.length);};
const INV=M('202610130003'),LOC=M('202610160003'),SV=M('20261017041727'),BR=M('20261017044739'),EX=M('20261017182845'),ST=M('20261017190930'),MED=M('20261127320000'),FIX=M('20261127280000'),RFX=M('20261202120000'),CAP=M('20261219360000'),ZR=M('20261220090000'),RD=M('20261220100000'),UR=M('20261223100000'),UN=M('20261210995000'),BL=M('20261125200000');
const U=(p,n)=>`0000000${p}-0000-4000-8000-`+String(n).padStart(12,'0'),WS=U(1,1),ME=U(9,1),ST1=U(3,1),L1=U(4,1);
// the purchase receipt with the highest-purchase price rule 20261017182845 put into it
const OLDP='price:=round(cost*(1+i.markup_percent/100),2);',NEWP='price:=round(greatest(cost,coalesce(clinic_finance.inventory_highest_purchase(i.id),0))*(1+i.markup_percent/100),2);';assert(EX.includes(OLDP+"','"+NEWP));
const RECEIVE=cut(LOC,'create or replace function public.inventory_receive_request(','end $$;').replace(OLDP,NEWP);assert(RECEIVE.includes(NEWP));
const SETUP=`create role anon;create role authenticated;create schema clinic_reception;create schema clinic_finance;create schema clinic_prices;
 create table public.admins(id uuid primary key,user_id uuid default gen_random_uuid(),active boolean default true,role text);insert into public.admins(id,role) values('${ME}','super_admin');
 create function public.my_admin_id() returns uuid language sql stable as $$select '${ME}'::uuid$$;create function clinic_finance.lock_day() returns void language sql as $$select$$;
 ${cut(INV,'create table if not exists public.inventory_items (','\n);')}
 alter table public.inventory_items add column track_lots boolean not null default false,add column use_standard_markup boolean not null default false,add column patient_billable boolean not null default false,add column pricing_kind text not null default 'supply',add column fixed_sale_price numeric(14,2),add column max_sale_price numeric(14,2);
 ${cut(INV,'create table if not exists public.inventory_price_history (','\n);')}
 create table public.inventory_lots(id uuid primary key default gen_random_uuid(),item_id uuid,lot_number text not null default '',expiry_date date,received_quantity numeric,unit_cost numeric not null default 0,supplier_name text default '',received_at timestamptz default now(),created_by uuid);
 create table public.inventory_movements(id uuid primary key default gen_random_uuid(),item_id uuid,location_id uuid default '${ST1}',lot_id uuid,movement_type text,quantity_delta numeric,unit_cost numeric(14,4) default 0,unit_sale_price numeric,margin_percent numeric,reference_type text,reference_id uuid,note text,created_by uuid,occurred_at timestamptz default now());
 create table public.inventory_requests(id uuid primary key default gen_random_uuid(),request_type text default 'purchase',status text default 'approved',supplier_name text default '',completed_at timestamptz);
 create table public.inventory_request_lines(id uuid primary key default gen_random_uuid(),request_id uuid,item_id uuid,quantity numeric,received_quantity numeric default 0,package_cost numeric);
 create function public.inventory_location_can(a uuid,b text) returns boolean language sql as $$select true$$;create function public.inventory_is_manager() returns boolean language sql as $$select true$$;
 ${cut(LOC,'create or replace function public.inventory_location_balance(','$$;')}
 ${cut(LOC,'create or replace function public.inventory_location_cost(','$$;')}
 ${cut(EX,'create function clinic_finance.inventory_highest_purchase(','$$;')}
 ${RECEIVE}
 ${cut(ST,'create table clinic_finance.inventory_pricing_settings(',"values(true);").replace(/ references public\.admins\(id\)/,'')}
 ${cut(ST,'create function clinic_finance.inventory_apply_standard()','execute function clinic_finance.inventory_apply_standard();')}
 create table public.inventory_audit_events(entity_id uuid,kind text,actor_id uuid,detail text);${cut(ST,'create function public.inventory_set_standard_markup(','end $$;')}
 ${cut(MED,'create or replace function public.inventory_medicine_no_markup()','end $$;')}create trigger inventory_medicine_no_markup before insert or update on public.inventory_items for each row execute function public.inventory_medicine_no_markup();
 ${cut(FIX,'create function public.inventory_fixed_price_guard()','end $$;')}create trigger zz_inventory_fixed_price before insert or update on public.inventory_items for each row execute function public.inventory_fixed_price_guard();
 ${cut(FIX,'create function public.inventory_fixed_price_history_guard()','end $$;')}create trigger inventory_fixed_price_history before insert on public.inventory_price_history for each row execute function public.inventory_fixed_price_history_guard();
 ${cut(CAP,'create function public.inventory_max_sale_price_guard()','end $$;')}create trigger zzz_inventory_max_sale_price before insert or update on public.inventory_items for each row execute function public.inventory_max_sale_price_guard();
 create table clinic_reception.workspaces(id uuid primary key,mode text);
 ${cut(SV,'create table clinic_reception.items(',');').replace(/ references clinic_reception\.\w+\(id\)/g,'')}
 alter table clinic_reception.items add column patient_billable boolean not null default false;
 ${cut(BL,'create function clinic_reception.items_billable_from_inventory()','end $$;')}create trigger items_billable_from_inventory before insert or update of inventory_item_id on clinic_reception.items for each row execute function clinic_reception.items_billable_from_inventory();
 ${cut(BL,'create function public.inventory_items_billable_mirror()','end $$;')}create trigger inventory_items_billable_mirror after insert or update of patient_billable on public.inventory_items for each row execute function public.inventory_items_billable_mirror();
 create table clinic_reception.locations(id uuid primary key,workspace_id uuid,inventory_location_id uuid);
 create table clinic_reception.suppliers(id uuid primary key,workspace_id uuid,name text);
 ${['purchases','purchase_lines','lots','movements'].map(t=>cut(SV,`create table clinic_reception.${t}(`,';\n').replace(/ references [\w.]+\(id\)/g,'')).join('\n')}
 alter table clinic_reception.movements add column inventory_movement_id uuid;
 ${['package_templates','services','doctor_agreements','orders','visits','allocations','supply_sales','supply_sale_lines','patient_supplies','visit_supply_adds'].map(t=>`create table clinic_reception.${t}(id uuid primary key default gen_random_uuid(),service_id uuid,order_id uuid,amount numeric);`).join('')}
 create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),order_id uuid,amount numeric);create table clinic_reception.service_billing(service_id uuid,item_id uuid,billable boolean);
 ${['entries','lines','invoices','bill_items'].map(t=>`create table clinic_finance.${t}(id uuid primary key default gen_random_uuid(),amount numeric);`).join('')}
 ${cut(SV,'create or replace function clinic_reception.number(','$$;')}
 create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns void language sql as $$insert into clinic_finance.entries(amount) values(p_amount)$$;
 ${cut(SV,'create or replace function clinic_reception.consume(','end $$;')}
 ${cut(SV,'create or replace function clinic_reception.catalog_operation(','end $$;')}
 ${cut(BR,'create or replace function clinic_reception.mirror_stock(','for each row execute function clinic_reception.mirror_stock();')}
 ${cut(BR,'create or replace function clinic_reception.sync_stock(','end $$;')}
 ${cut(BR,'create or replace function clinic_reception.mirror_item_price(','for each row execute function clinic_reception.mirror_item_price();')}
 ${cut(RFX,'create function clinic_reception.fixed_price_guard()','execute function clinic_reception.fixed_price_follow();')}
 ${cut(ZR,'create table clinic_reception.price_zero_events(','actor_id uuid);')}
 ${cut(ZR,'create function clinic_reception.price_keep_reception()','execute function clinic_reception.price_keep_inventory();')}
 ${cut(ZR,'create function clinic_reception.supply_price_missing(','execute function clinic_reception.price_missing_guard();')}
 ${cut(RD,'create table clinic_reception.price_round_events(','ceiling numeric(14,2));')}
 ${cut(RD,'create function clinic_reception.round_item_price(','$$;')}
 ${cut(RD,'create function clinic_reception.price_round_reception()','execute function clinic_reception.price_round_inventory();')}
 ${cut(UR,'create table clinic_prices.unit_rounding(',"values ('nearest');")}
 ${cut(UR,'create function clinic_prices.round_unit(','$$;')}
 ${cut(UR,'create or replace function clinic_reception.round_item_price(','$$;')}
 ${cut(UR,'create or replace function clinic_reception.price_round_reception()','end $$;')}
 ${cut(UR,'create or replace function clinic_reception.price_round_inventory()','end $$;')}
 ${UN.replace(/^begin;$/m,'').replace(/^commit;$/m,'').replace(/set local[^;]*;/,'')}
 create table clinic_finance.supply_price_reviews(${cut(SPR,'create table clinic_finance.supply_price_reviews(',';').split('supply_price_reviews(')[1]}create unique index supply_price_review_pending on clinic_finance.supply_price_reviews(item_id) where status = 'pending';
 ${cut(SPR,'create function clinic_finance.supply_price_hold(','end $$;')}
 ${cut(SPR,'create function clinic_finance.supply_price_hold_movement()','execute function clinic_finance.supply_price_hold_movement();')}
 insert into clinic_reception.workspaces values('${WS}','live');insert into clinic_reception.locations values('${L1}','${WS}','${ST1}');`;
module.exports={SETUP,MIG,RB,LIVE,U,WS,ME,ST1,L1};
if(require.main===module)(async()=>{
 const mk=async()=>{const d=new PGlite();await d.exec(SETUP);return d;},rows=async(d,s)=>(await d.query(s)).rows;let seq=0;
 const T=d=>{const t={d,
  item:async(o={})=>{const n=++seq,x={id:U(2,n),rx:U(5,n)};const c={markup_percent:25,current_sale_price:0,patient_billable:true,track_lots:false,...o};
   await d.exec(`insert into public.inventory_items(id,sku,name,base_unit,created_by,${Object.keys(c).join(',')}) values('${x.id}','IT-${n}','item ${n}','pc','${ME}',${Object.values(c).map(v=>v===null?'null':typeof v==='string'?`'${v}'`:v).join(',')});
    insert into clinic_reception.items(id,workspace_id,code,name,unit,markup,inventory_item_id,patient_billable) values('${x.rx}','${WS}','C${n}','item ${n}','pc',${c.markup_percent},'${x.id}',${c.patient_billable})`);return x;},
  buy:async(x,cost,lot,q=10)=>{const r=(await rows(d,`with r as(insert into public.inventory_requests default values returning id),l as(insert into public.inventory_request_lines(request_id,item_id,quantity,package_cost) select id,'${x.id}',${q},${cost} from r) select id from r`))[0].id;
   await d.query('select public.inventory_receive_request($1::uuid,$2::jsonb,$3)',[r,JSON.stringify([{item_id:x.id,quantity:q,...(lot?{lot_number:lot,expiry_date:lot<'M'?'2030-01-01':'2029-01-01'}:{})}]),'']);},
  lot:async(x,cost,type='opening_balance',ref='import')=>{const id=(await rows(d,`insert into public.inventory_lots(item_id,lot_number,received_quantity,unit_cost,created_by) values('${x.id}','X${cost}',10,${cost},'${ME}') returning id`))[0].id;await d.exec(`insert into public.inventory_movements(item_id,lot_id,movement_type,quantity_delta,unit_cost,reference_type,created_by) values('${x.id}','${id}','${type}',10,${cost},'${ref}','${ME}')`);return id;},
  sync:()=>d.exec(`select clinic_reception.sync_stock('${WS}')`),
  use:async(x,q,kind='sale',src=U(7,++seq))=>{await t.sync();return +(await rows(d,`select clinic_reception.consume('${WS}','${x.rx}','${L1}',${q},'${kind}','${src}') c`))[0].c;},
  see:async x=>{const r=(await rows(d,`select rx.sale_price rp,rx.highest_cost rc,i.current_sale_price sp,coalesce(clinic_finance.inventory_highest_purchase(i.id),0) sc,(select l.unit_cost from clinic_reception.lots l where l.item_id=rx.id and l.inventory_unlotted) ul,public.inventory_location_cost('${ST1}',i.id,null,false) su from clinic_reception.items rx join public.inventory_items i on i.id=rx.inventory_item_id where rx.id='${x.rx}'`))[0];return Object.fromEntries(Object.entries(r).map(([k,v])=>[k,v===null?null:+v]));},
  written:async f=>{const s="select id,ctid::text c from clinic_reception.items union all select id,ctid::text from clinic_reception.lots",b=new Map((await rows(d,s)).map(r=>[r.id,r.c]));await f();return (await rows(d,s)).filter(r=>b.has(r.id)&&b.get(r.id)!==r.c).length;}};return t;};
 const both=(s,p,c,m)=>{assert.deepEqual([s.rp,s.sp],[p,p],m+': price');assert.deepEqual([s.rc,s.sc],[c,c],m+': cost');};
 const defs=d=>rows(d,"select pg_get_functiondef(f::regprocedure) d from unnest(array['clinic_reception.sync_stock(uuid)','clinic_reception.catalog_operation(uuid,text,jsonb,uuid)']) f union all (select pg_get_triggerdef(oid) from pg_trigger where not tgisinternal order by 1)");
 // ---- before: the fault
 {const t=T(await mk()),a=await t.item();await t.buy(a,100);await t.sync();await t.buy(a,200);await t.sync();const s=await t.see(a);
  assert.deepEqual([s.sp,s.sc,s.rp,s.ul],[250,200,125,100],'before: the store says 250 / 200, the reception sells at 125 with the first cost');
  assert(await t.written(t.sync)>=1,'before: an unchanged item is rewritten');}
 // ---- after
 const d=await mk(),t=T(d),d0=await defs(d);
 // items that live before the file: the list says what will change, the first copy does exactly that
 const old={same:await t.item({track_lots:true}),nolot:await t.item(),free:await t.item({patient_billable:false}),typed:await t.item({track_lots:true}),dear:await t.item({track_lots:true}),fixed:await t.item({pricing_kind:'fixed',fixed_sale_price:50}),none:await t.item({patient_billable:true})};
 await t.buy(old.same,40,'L1');await t.buy(old.nolot,100);await t.sync();await t.buy(old.nolot,200);await t.buy(old.free,8);await t.buy(old.typed,10,'L1');await t.lot(old.dear,80);await t.sync();await t.buy(old.dear,40,'L2');await t.buy(old.fixed,10);await t.sync();
 await d.exec(`update public.inventory_items set current_sale_price=20 where id='${old.typed.id}'`);await t.sync();
 await t.use(old.nolot,2);const charged=await rows(d,"select * from clinic_reception.movements where kind='sale'");assert.equal(+charged[0].sale_price,125);
 const res=async s=>(await d.exec(s)).filter(r=>r.fields&&r.fields.length).pop().rows,list=await res(LIST),line=x=>list.find(r=>r.code===x);
 assert.deepEqual(list.filter(r=>r.code!=='TOTAL').map(r=>[r.code,r.kind[0],+r.price_today,+r.price_after]).sort(),[['IT-'+(+old.nolot.id.slice(-6)),'3',125,250],['IT-'+(+old.free.id.slice(-6)),'1',0,10],['IT-'+(+old.typed.id.slice(-6)),'5',12.5,20],['IT-'+(+old.dear.id.slice(-6)),'4',100,50]].sort());
 assert.equal(list.filter(r=>r.code==='TOTAL').length,4);
 // the whole live file runs here and keeps nothing
 const snap=async()=>JSON.stringify([await rows(d,'select * from clinic_reception.items order by id'),await rows(d,'select * from clinic_reception.lots order by id'),await rows(d,'select * from clinic_reception.movements order by id'),await rows(d,'select * from public.inventory_items order by id')]),s0=await snap();
 const out=await res(LIVE);if(process.env.SHOW)console.table(out);assert.deepEqual(out.filter(r=>r.result!=='PASS'),[]);assert.equal(out.length,26);assert.match(out.find(r=>/changed are exactly the listed/.test(r.step)).actual,/^listed 4 · changed 4 \(dearer 3, cheaper 1\)/);
 assert.equal(await snap(),s0,'the live file keeps nothing');assert.deepEqual(await defs(d),d0);
 // the live comparison notices a wrong copy
 const bad=LIVE.replace('clinic_reception.round_item_price(i.current_sale_price, i.max_sale_price)::numeric(14,2)) price) s\n   where rx.workspace_id','i.current_sale_price + 1) price) s\n   where rx.workspace_id');assert.notEqual(bad,LIVE);assert((await res(bad)).some(r=>r.result==='FAIL'),'a wrong price is noticed');
 // refused beside an unknown trigger, and twice
 await d.exec('create function t_x() returns trigger language plpgsql as $$begin return new;end$$;create trigger other_one before update on clinic_reception.items for each row execute function t_x()');await assert.rejects(()=>d.exec(MIG),/other_one/);await d.exec('rollback;drop trigger other_one on clinic_reception.items');
 await d.exec(MIG);assert.equal(await (async()=>JSON.stringify(await rows(d,'select id,sale_price,highest_cost from clinic_reception.items order by id')))(),JSON.stringify(JSON.parse(s0)[0].map(r=>({id:r.id,sale_price:r.sale_price,highest_cost:r.highest_cost}))),'applying changes no price');
 await assert.rejects(()=>d.exec(MIG),/من قبل/);await d.exec('rollback');await t.sync();
 // at release nothing changes: the four keep today's price; one code, a price typed in the store, then the rest
 const code=x=>'IT-'+(+x.id.slice(-6)),kept=async()=>(await rows(d,'select i.sku from clinic_reception.store_price_keep k join public.inventory_items i on i.id=k.item_id order by 1')).map(r=>r.sku);
 assert.deepEqual(await kept(),[old.nolot,old.free,old.typed,old.dear].map(code).sort());assert.deepEqual([(await t.see(old.nolot)).rp,(await t.see(old.free)).rp,(await t.see(old.typed)).rp,(await t.see(old.dear)).rp],[125,0,12.5,100],'kept');assert.equal(await t.written(t.sync),0);
 await d.exec(`select clinic_reception.store_price_take(array['${code(old.nolot)}'])`);assert.deepEqual([(await t.see(old.nolot)).rp,(await t.see(old.free)).rp],[250,0]);
 await d.exec(`update public.inventory_items set current_sale_price=55 where id='${old.dear.id}'`);assert.equal((await t.see(old.dear)).rp,55,'a new price in the store is a decision');assert.deepEqual(await kept(),[old.free,old.typed].map(code).sort());await t.sync();assert.equal((await t.see(old.dear)).rp,55);
 await d.exec(`update public.inventory_items set current_sale_price=50 where id='${old.dear.id}';select clinic_reception.store_price_take()`);assert.deepEqual(await kept(),[]);
 both(await t.see(old.nolot),250,200,'no lot');both(await t.see(old.same),50,40,'with a lot, unchanged');assert.equal((await t.see(old.free)).rp,10);assert.equal((await t.see(old.typed)).rp,20,'the price typed in the store stands');
 assert.equal((await t.see(old.dear)).rp,50);{const s=await t.see(old.fixed);assert.deepEqual([s.rp,s.sp,s.rc],[50,50,10],'fixed price stays');}
 assert.deepEqual(await rows(d,"select * from clinic_reception.movements where kind='sale'"),charged,'what was charged is not repriced');assert.equal((await rows(d,"select count(*)::int n from public.inventory_movements where reference_type='reception'"))[0].n,1);
 // the no-lot cost is the store's average, before and after a sale
 {const s=await t.see(old.nolot);assert(Math.abs(s.ul-s.su)<0.0001,'no-lot cost '+s.ul+' = store '+s.su);}
 assert.equal(await t.written(t.sync),0,'nothing changed: nothing written');
 // new items: 100 then 200, without and with lots; the price is there before any copy runs
 const n=await t.item(),l=await t.item({track_lots:true});await t.buy(n,100);await t.buy(l,100,'Z1');both({...(await t.see(n)),rc:100},125,100,'bought once');await t.sync();both(await t.see(n),125,100,'no lot, first');assert.equal((await t.see(n)).ul,100);
 await t.buy(n,200);await t.buy(l,200,'A2');assert.equal((await t.see(n)).rp,250,'the new price reaches the reception at once');assert.equal(await t.written(t.sync),3,'only the two items and the no-lot cost are written');both(await t.see(n),250,200,'no lot, second');both(await t.see(l),250,200,'with lots');assert.equal((await t.see(n)).ul,150);
 // first expiry first, each lot at its own cost, one price; an included item goes at cost with no price
 await t.use(l,12);assert.deepEqual((await rows(d,`select quantity::float q,unit_cost::float c,sale_price::float p from clinic_reception.movements where item_id='${l.rx}' and kind='sale' order by unit_cost`)),[{q:-10,c:100,p:250},{q:-2,c:200,p:250}]);
 assert.equal(await t.use(n,2,'included'),300);assert.equal(+(await rows(d,`select sale_price from clinic_reception.movements where item_id='${n.rx}' and kind='included'`))[0].sale_price,0);
 // a cheaper purchase later keeps the highest price; the average cost moves
 await t.buy(n,50);await t.sync();both(await t.see(n),250,200,'cheaper later');{const s=await t.see(n);assert(s.ul<150&&Math.abs(s.ul-s.su)<0.0001);}
 // sale and receipt one after the other, in either order: each sale carries the price and cost of its own moment
 {const x=await t.item();await t.buy(x,100);await t.use(x,1);await t.buy(x,200);await t.use(x,1);const m=await rows(d,`select sale_price::float p,unit_cost::float c from clinic_reception.movements where item_id='${x.rx}' and kind='sale' order by sale_price`);assert.deepEqual(m.map(r=>r.p),[125,250]);assert.equal(m[0].c,100);assert(Math.abs(m[1].c-2900/19)<0.001);}
 // zero price: a billable item is refused, nothing half done; one that lost its price keeps the old one, logged once
 const z=await t.item();await d.exec(`insert into public.inventory_movements(item_id,movement_type,quantity_delta,unit_cost) values('${z.id}','opening_balance',5,0);insert into clinic_reception.services(id) values('${U(6,1)}');insert into clinic_reception.orders(id,service_id) values('${U(7,999)}','${U(6,1)}')`);
 await assert.rejects(()=>t.use(z,1,'sale',U(7,999)),/سعر الصنف غير محدد — راجع المخزن/);assert.equal((await rows(d,`select count(*)::int n from clinic_reception.movements where item_id='${z.rx}' and kind<>'count'`))[0].n,0);
 await d.exec(`update clinic_reception.items set sale_price=7 where id='${z.rx}'`);await t.sync();await t.sync();assert.equal((await t.see(z)).rp,7);assert.equal((await rows(d,`select count(*)::int n from clinic_reception.price_zero_events where reception_item_id='${z.rx}'`))[0].n,1);assert.equal(await t.written(t.sync),0);
 // rounding, ceiling, medicine
 {const r=await t.item({markup_percent:35});await t.buy(r,7.7);await t.sync();both(await t.see(r),10.5,7.7,'quarter pound');const c=await t.item({markup_percent:0,current_sale_price:12.4,max_sale_price:12.4});await t.sync();assert.equal((await t.see(c)).rp,12.4,'the ceiling is kept');assert.equal(await t.written(t.sync),0);
  const m=await t.item({pricing_kind:'medicine',markup_percent:0});await t.buy(m,90,'M1');await t.buy(m,110,'M2');await t.sync();both(await t.see(m),110,110,'medicine at its public price');}
 // what only the copy back did is the store's own now: a lot outside a purchase order, and a new markup on an item known only by its lots
 {const p=await t.item({track_lots:true});await t.lot(p,60);assert.deepEqual([(await t.see(p)).rp,(await t.see(p)).sp],[75,75]);await t.lot(p,40);assert.equal((await t.see(p)).sp,75,'a cheaper lot changes nothing');
  await d.exec(`select public.inventory_set_standard_markup(50,true)`);assert.deepEqual([(await t.see(p)).rp,(await t.see(p)).sp],[90,90]);
  // a supply that has a price, or came by a purchase, waits for approval (20261228180000) instead of taking the new price; the pharmacy purchase is listed once
  const wait=async x=>(await rows(d,`select unit_cost::float c,quantity::float q from clinic_finance.supply_price_reviews where item_id='${x.id}' and status='pending'`));
  await t.lot(p,100);await t.sync();assert.deepEqual([(await t.see(p)).rp,(await t.see(p)).sp,(await t.see(p)).rc],[90,90,100]);assert.deepEqual(await wait(p),[{c:100,q:10}]);
  const u=await t.item({track_lots:true});await t.lot(u,60,'receipt','pharmacy_purchase');await t.sync();assert.deepEqual([(await t.see(u)).rp,(await t.see(u)).sp],[0,0],'a new supply is not priced before approval');assert.deepEqual(await wait(u),[{c:60,q:10}]);
  const md=await t.item({track_lots:true,pricing_kind:'medicine',markup_percent:0});await t.lot(md,60,'receipt','pharmacy_purchase');assert.deepEqual([(await t.see(md)).rp,(await t.see(md)).sp],[60,60],'a medicine as before');
  const f=await t.item({track_lots:true,pricing_kind:'fixed',fixed_sale_price:30});await t.lot(f,60);await t.sync();assert.deepEqual([(await t.see(f)).rp,(await t.see(f)).sp,(await t.see(f)).rc],[30,30,60]);}
 // a purchase received from the reception screen; the practice workspace keeps its own formula
 {const s=await t.item({track_lots:true});await t.buy(s,100,'Z1');await t.sync();const recv=async(ws,rx,loc)=>{const pu=U(8,++seq),pl=U(8,++seq);await d.exec(`insert into clinic_reception.purchases(id,workspace_id,supplier_id,reference,created_by,status,note) values('${pu}','${ws}','${U(8,900)}','r${seq}','${ME}','approved','n');insert into clinic_reception.purchase_lines(id,purchase_id,item_id,quantity,unit_cost) values('${pl}','${pu}','${rx}',4,300)`);
   await d.query('select clinic_reception.catalog_operation($1::uuid,$2,$3::jsonb,$4::uuid)',[ws,'receive_purchase',JSON.stringify({id:pu,location_id:loc,lines:[{line_id:pl,quantity:'4',lot_number:'R'+seq,expiry_date:'2031-01-01'}]}),ME]);};
  await recv(WS,s.rx,L1);const v=await t.see(s);assert.deepEqual([v.rp,v.sp,v.rc],[125,125,300],'the supply waits for its new price');
  await d.exec(`insert into clinic_reception.workspaces values('${U(1,2)}','trial');insert into clinic_reception.locations values('${U(4,2)}','${U(1,2)}',null);insert into clinic_reception.items(id,workspace_id,code,name,unit,markup) values('${U(5,900)}','${U(1,2)}','T','practice','pc',10);drop trigger reception_stock_bridge on clinic_reception.movements`);
  await recv(U(1,2),U(5,900),U(4,2));assert.equal(+(await rows(d,`select sale_price from clinic_reception.items where id='${U(5,900)}'`))[0].sale_price,330);await d.exec('create trigger reception_stock_bridge after insert on clinic_reception.movements for each row execute function clinic_reception.mirror_stock()');}
 await t.sync();assert.equal(await t.written(t.sync),0);
 // exact rollback, refused over a later change
 await d.exec("do $$begin execute replace(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure),'-- Match by immutable IDs only.','-- later');end$$");await assert.rejects(()=>d.exec(RB),/الأحدث الأول/);await d.exec("rollback;do $$begin execute replace(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure),'-- later','-- Match by immutable IDs only.');end$$");
 await d.exec(RB);assert.deepEqual((await defs(d)).map(r=>r.d).sort(),d0.map(r=>r.d).sort(),'exact rollback');
 console.log('PASS one source for item price and cost: fault shown before, same price and cost after (with and without lots), 26 live rows, exact rollback.');process.exit(0);
})().catch(e=>{console.error(String(e.message).slice(0,1800),(e.stack||'').split('\n').filter(x=>x.includes('stock-price-one')).join(' '),e.where||'',e.detail||'');process.exit(1);});
