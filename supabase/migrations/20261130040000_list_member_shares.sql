-- Union patient share as an AMOUNT per list line (owner + Dr. Dina 2026-11-30, relayed by main 7: «نسبة تحمّل العضو وأهله تتسجّل
-- مبلغ لكل خدمة زي ما مكتوبة في اللوايح»). The syndicate lists give, per line, the total, what the member (and family) pays, and what
-- the parents pay, e.g. 5804: total 407, member 285, parents 285.
--   clinic_prices.list_member_shares: one row per (reference list, source code, source name). It is keyed by the list's own code/name
--   (not by our service), so it is filled when the list is imported and stays valid however the names are later linked to services;
--   the service is found through clinic_prices.items (same list_id + external_code / external_name).
--   member_share = «العضو يدفع» (member / spouse / children), parents_share = «الوالدين يدفعوا». Both are amounts in EGP, 0..total.
--   parents_share NULL = «مش مغطى للوالدين» (the line is not covered for parents: they pay the whole price).
-- Schema only: nothing reads it yet. Booking (reception picks «عضو / أسرة» or «والدين») and the coverage computed from these amounts
-- come in a later PR. No price changes. Private table (RLS on, no grants); written only by migrations / SECURITY DEFINER code.
-- Rollback: supabase/rollbacks/20261130040000_list_member_shares.rollback.sql
begin;
create table if not exists clinic_prices.list_member_shares(
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references clinic_prices.lists(id),
  external_code text not null default '',
  external_name text not null default '',
  total numeric(14,2) not null check (total > 0),
  member_share numeric(14,2) not null check (member_share >= 0),
  parents_share numeric(14,2) check (parents_share >= 0),
  source_ref jsonb not null default '{}',
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  unique (list_id, external_code, external_name),
  check (external_code <> '' or external_name <> ''),
  check (member_share <= total and (parents_share is null or parents_share <= total)));
create index if not exists list_member_shares_code on clinic_prices.list_member_shares(list_id, external_code);
alter table clinic_prices.list_member_shares enable row level security;
revoke all on clinic_prices.list_member_shares from public, anon, authenticated;
comment on table clinic_prices.list_member_shares is 'Union patient share per list line, as amounts (member / parents; parents_share NULL = not covered for parents). Owner + Dr. Dina 2026-11-30.';
commit;
