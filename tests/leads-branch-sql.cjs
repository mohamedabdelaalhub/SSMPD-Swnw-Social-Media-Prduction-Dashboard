// ci:fast
// 20261210460000 «الليدز لكل فرع» step B1 (PGlite), owner 2026-12-10 «كل فرع لوحده ف الليدز» / «الحاجات دي كلها المفروض ما تظهرش في زمزم»:
//   - every existing lead = Sono through the column default — no UPDATE fired (a raising BEFORE UPDATE guard proves it), every other column
//     byte-identical (md5 before = after);
//   - RLS (restrictive, on top of the existing permissive policies): reception (Sono) sees Sono only; a Zamzam-only account Zamzam only; the
//     owner / financial manager every branch with «كل الفروع», the picked branch otherwise; child table lead_attempts follows the lead;
//   - stamp: reception into Zamzam refused; a Zamzam-only account's default → Zamzam; service unrestricted; the branch never changes;
//   - second run refused; exact rollback; live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210460000_leads_branch.sql'), RB = R('supabase/rollbacks/20261210460000_leads_branch.rollback.sql');
const LIVE = R('tests/leads-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const SA = U(1), FM = U(2), REC = U(5), ZREC = U(6);
const UID = id => id.replace(/^00000000/, '11111111');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema auth;
    create table public.admins(id uuid primary key, user_id uuid, role text);
    insert into public.admins values ('${SA}','${UID(SA)}','super_admin'),('${FM}','${UID(FM)}','financial_manager'),('${REC}','${UID(REC)}','reception'),('${ZREC}','${UID(ZREC)}','reception');
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','سونو'),('${ZM}','زمزم'),('${GR}','إدارة المجموعة');
    create table public.branch_settings(branch_id uuid primary key, is_default boolean, sort int); insert into public.branch_settings values ('${SONO}',true,1),('${ZM}',false,2),('${GR}',false,3);
    create view clinic_finance.branch_list as select b.id, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[]
      when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create table public.leads(id uuid primary key default gen_random_uuid(), customer_name text not null, phone_raw text, source text not null default 'whatsapp', current_status text not null default 'new', created_at timestamptz not null default now());
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid references public.leads(id), note text);
    create function public.no_update() returns trigger language plpgsql as $$ begin if current_setting('test.guard', true) = 'on' then raise exception 'an UPDATE fired'; end if; return new; end $$;
    create trigger trg_log_lead_field_changes before update on public.leads for each row execute function public.no_update();
    alter table public.leads enable row level security; alter table public.lead_attempts enable row level security;
    create policy "leads select" on public.leads for select using (true); create policy "leads insert" on public.leads for insert with check (true); create policy "leads update" on public.leads for update using (true);
    create policy "attempts read" on public.lead_attempts for select using (true);
    grant usage on schema public, auth, clinic_finance to authenticated; grant select, insert, update on public.leads, public.lead_attempts to authenticated;
    grant select on all tables in schema clinic_finance to authenticated; grant select on public.admins, public.admin_branches, public.admin_active_branch, public.branch_settings, public.inventory_branches to authenticated;
    insert into public.leads(customer_name, phone_raw) select 'ليد ' || g, '0100000' || lpad(g::text, 4, '0') from generate_series(1, 30) g;
    insert into public.lead_attempts(lead_id, note) select id, 'محاولة' from public.leads;`);
  const one = async q => (await db.query(q)).rows[0];
  const sig = `select md5(string_agg(id::text || customer_name || coalesce(phone_raw, '') || source || current_status || created_at::text, ',' order by id)) s, count(*)::int n from public.leads`;
  const before = await one(sig);
  await db.exec(`select set_config('test.guard', 'on', false)`); await db.exec(MIG); await db.exec(`select set_config('test.guard', '', false)`);
  assert.deepEqual(await one(sig), before, 'every other column byte-identical, no lead added or lost');
  assert.equal((await one(`select count(*)::int n from public.leads where branch_id = '${SONO}'`)).n, 30, 'every existing lead = Sono');
  await db.exec(`insert into public.leads(customer_name, branch_id) values ('ليد زمزم', '${ZM}'); insert into public.lead_attempts(lead_id, note) select id, 'زمزم' from public.leads where branch_id = '${ZM}';`);
  const as = async (id, branch) => { await db.exec(`reset role; select set_config('test.uid', '${id ? UID(id) : ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`);
    if (id) await db.exec('set role authenticated'); };
  const seen = async () => ({ l: (await one('select count(*)::int n from public.leads')).n, a: (await one('select count(*)::int n from public.lead_attempts')).n });
  await as(REC); assert.deepEqual(await seen(), { l: 30, a: 30 }, 'reception: Sono leads + attempts only');
  await assert.rejects(db.query(`insert into public.leads(customer_name, branch_id) values ('x', '${ZM}')`), /ليس لديك صلاحية|row-level security/, 'reception cannot create a Zamzam lead');
  await as(ZREC); assert.deepEqual(await seen(), { l: 1, a: 1 }, 'Zamzam-only account: Zamzam only');
  assert.equal((await one(`insert into public.leads(customer_name) values ('ليد زمزم تاني') returning branch_id`)).branch_id, ZM, 'Zamzam-only default → Zamzam');
  await as(SA, null); assert.equal((await seen()).l, 32, 'owner «كل الفروع»: both');
  await as(SA, ZM); assert.deepEqual(await seen(), { l: 2, a: 1 }, 'owner with Zamzam picked: Zamzam only');
  await as(FM, SONO); assert.equal((await seen()).l, 30, 'financial manager with Sono picked: Sono');
  await as(SA, null); await assert.rejects(db.query(`update public.leads set branch_id = '${ZM}' where branch_id = '${SONO}'`), /فرع الليد مايتغيرش/);
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(`delete from public.lead_attempts where note = 'زمزم'; delete from public.leads where customer_name like 'ليد زمزم%'`);
  await db.exec(RB);
  assert.deepEqual(await one(sig), before, 'rollback leaves the leads as they were');
  assert.equal((await one(`select count(*)::int n from pg_policy where polname = 'leads_branch_scope'`)).n, 0);
  assert.equal((await one(`select count(*)::int n from information_schema.columns where table_name = 'leads' and column_name = 'branch_id'`)).n, 0);
  console.log('leads-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
