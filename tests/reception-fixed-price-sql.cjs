// ci:fast
// Fixed sale prices reach the reception bill (20261202120000): clinic_reception.items linked to a fixed inventory item always keep the
// fixed price — whatever path writes sale_price (the sync_stock formula cost × (1+markup) is the case that broke it); changing / setting
// the fixed price on the inventory item updates the reception row; non-fixed items keep the computed price; rollback removes the triggers.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const db=new PGlite();const q=async(s,a)=>(await db.query(s,a||[])).rows;
 await db.exec(`create role anon;create role authenticated;create schema clinic_reception;
  create table public.inventory_items(id uuid primary key default gen_random_uuid(),name text,pricing_kind text default 'supply',fixed_sale_price numeric(14,2),current_sale_price numeric(14,2),markup_percent numeric default 20);
  create table clinic_reception.items(id uuid primary key default gen_random_uuid(),workspace_id uuid,inventory_item_id uuid,markup numeric default 20,highest_cost numeric default 0,sale_price numeric(14,2));
  -- the old formula path (sync_stock line 92), simplified
  create function clinic_reception.recompute(c numeric) returns void language sql as $$update clinic_reception.items set highest_cost=c,sale_price=round(c*(1+markup/100),2)$$;`);
 const [bc]=await q("insert into inventory_items(name,pricing_kind,fixed_sale_price,current_sale_price) values('بي كومب امبول','fixed',25,25) returning id");
 const [gz]=await q("insert into inventory_items(name,current_sale_price) values('شاش',12) returning id");
 const [nw]=await q("insert into inventory_items(name,current_sale_price) values('كيتولاك امبول',9.6) returning id");
 await q("insert into clinic_reception.items(inventory_item_id,sale_price) values($1,8),($2,12),($3,9.6)",[bc.id,gz.id,nw.id]);
 const price=async id=>+(await q('select sale_price from clinic_reception.items where inventory_item_id=$1',[id]))[0].sale_price;
 assert.equal(await price(bc.id),8,'before: the bug (fixed 25, reception 8)');
 await db.exec(fs.readFileSync('supabase/migrations/20261202120000_reception_fixed_price.sql','utf8'));
 assert.equal(await price(bc.id),25,'one-time resync');assert.equal(await price(gz.id),12,'non-fixed untouched');
 await q('select clinic_reception.recompute(6.67)');assert.equal(await price(bc.id),25,'the cost × markup path cannot undo it');assert.equal(await price(gz.id),8,'non-fixed still follows the formula');
 await q("update inventory_items set pricing_kind='fixed',fixed_sale_price=20 where id=$1",[nw.id]);assert.equal(await price(nw.id),20,'set fixed → reception follows');
 await q("update inventory_items set fixed_sale_price=27 where id=$1",[bc.id]);assert.equal(await price(bc.id),27,'fixed price changed → follows');
 await q("insert into clinic_reception.items(inventory_item_id,sale_price) values($1,1)",[bc.id]);assert.equal(+(await q('select max(sale_price) m from clinic_reception.items where inventory_item_id=$1',[bc.id]))[0].m,27);
 assert.equal(+(await q('select min(sale_price) m from clinic_reception.items where inventory_item_id=$1',[bc.id]))[0].m,27,'a new linked row takes the fixed price');
 await q("update inventory_items set pricing_kind='supply',fixed_sale_price=null where id=$1",[nw.id]);await q('select clinic_reception.recompute(10)');assert.equal(await price(nw.id),12,'left fixed → formula again');
 let e=null;try{await db.exec(fs.readFileSync('supabase/migrations/20261202120000_reception_fixed_price.sql','utf8'));}catch(x){e=x;}assert.match(e&&e.message,/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202120000_reception_fixed_price.rollback.sql','utf8'));
 await q('select clinic_reception.recompute(10)');assert.equal(+(await q('select min(sale_price) m from clinic_reception.items where inventory_item_id=$1',[bc.id]))[0].m,12,'rollback: formula again');
 console.log('PASS reception fixed price sql: one-time resync, formula path cannot override fixed, inventory fixed changes follow, new rows, leaving fixed restores the formula, rerun refused, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
