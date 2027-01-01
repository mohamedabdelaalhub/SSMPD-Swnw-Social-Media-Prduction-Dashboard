// The pieces of the live stores that the hospital services READ, for PGlite: items, stores, movements and the real balance and cost functions (202610160003).
const fs = require('fs');
const src = fs.readFileSync('supabase/migrations/202610160003_inventory_locations_transfers.sql', 'utf8'), real = n => { const i = src.indexOf('create or replace function public.' + n + '('); return src.slice(i, src.indexOf('$$;', i) + 3); };
module.exports = db => db.exec(`create table public.inventory_items(id uuid primary key, name text not null, base_unit text not null default 'وحدة', active boolean not null default true);
  create table public.inventory_locations(id uuid primary key, branch_id uuid references public.inventory_branches(id), name text not null, kind text not null, active boolean not null default true);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid not null references public.inventory_items(id), location_id uuid not null references public.inventory_locations(id), quantity_delta numeric(14,3) not null, unit_cost numeric(14,2) not null default 0, lot_id uuid);
  ${real('inventory_location_balance')} ${real('inventory_location_cost')} select public.ro_wall_attach();`);
