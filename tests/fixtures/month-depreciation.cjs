// Fixture for «إهلاك الشهر» (20261222180000): the H3 branch-scope fixture (its schema + the business command, finance_business_v1, post and
// stamp_branch bodies verbatim from the server) with H/H2/H3 applied, plus what the month screen needs: accounts, periods, the
// day lock, the real access rule per role, the unique month index, the request list and a minimal «للمراجعة النهاردة». Invented data only.
const fs = require('fs'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const src = R('tests/finance-branch-scope-h3-sql.cjs');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = U(2), ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), ZACC = U(4), REC = U(5), SA2 = U(6);
const HELPERS = (a => a.slice(a.indexOf('create function clinic_finance.visible_branches()'), a.indexOf('revoke all on function clinic_finance.visible_branches()')))(R('supabase/migrations/20261210150000_finance_branch_scope_a.sql'));
const block = (() => { const a = src.indexOf('await db.exec(`create role authenticated') + 'await db.exec(`'.length, z = src.indexOf('${HELPERS}`);', a); return src.slice(a, z) + '${HELPERS}'; })();
const SCHEMA = new Function('SONO', 'ZM', 'SA', 'FM', 'ACC', 'ZACC', 'HELPERS', 'U', 'return `' + block + '`')(SONO, ZM, SA, FM, ACC, ZACC, HELPERS, U);
const ANCHOR = "select * from clinic_finance.business_requests where clinic_finance.allowed('review') or created_by=me order by created_at desc limit 200 offset p_offset";
const EXTRA = `
  insert into public.admins values ('${REC}','reception','استقبال تجربة'),('${SA2}','super_admin','مالك تجربة 2');
  create table clinic_finance.accounts(code text primary key, name text); insert into clinic_finance.accounts values ('5221','مصروف الإهلاك'),('1291','مجمع الإهلاك'),('1211','أصول');
  create table clinic_finance.periods(closed_through date primary key, created_by uuid, created_at timestamptz default now());
  create unique index finance_depreciation_month on clinic_finance.business_requests((payload->>'asset_id'),(payload->>'month')) where kind='depreciation' and status in ('pending','approved');
  create or replace function clinic_finance.lock_day() returns void language plpgsql security definer set search_path=pg_catalog,public as $$
    begin perform pg_advisory_xact_lock(927311);if exists(select 1 from clinic_finance.periods where closed_through>=(now() at time zone 'Africa/Cairo')::date) then raise exception 'الفترة المالية مقفلة';end if;end $$;
  create or replace function clinic_finance.allowed(text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
    select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager') or (public.has_role('accountant') and $1 <> 'review')) $$;
  create or replace function clinic_finance.require_access(text) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
    begin if not clinic_finance.allowed($1) then raise exception 'ليس لديك صلاحية' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
  create function clinic_finance.manual_snapshot_base(p_from date,p_to date,p_offset integer default 0) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
    declare v jsonb:='{}';me uuid:=clinic_finance.require_access('view');begin
    if clinic_finance.allowed('review') or clinic_finance.allowed('create') then v:=v||jsonb_build_object('business_requests',(select coalesce(jsonb_agg(x),'[]') from(${ANCHOR})x));end if;return v;end $$;
  create function public.clinic_finance_close_period(p_through date) returns date language plpgsql security definer set search_path=pg_catalog,public as $$
    declare me uuid:=clinic_finance.require_access('review'); begin insert into clinic_finance.periods values(p_through,me,now()); return p_through; end $$;
  create function public.clinic_review_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
    select jsonb_build_object('visible', clinic_finance.allowed('view'), 'can_review', clinic_finance.allowed('review'), 'treasury', jsonb_build_object('configured', false), 'shifts', '[]'::jsonb, 'open_shifts', '[]'::jsonb,
      'handovers', '[]'::jsonb, 'requests', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0)) $$;
  revoke all on function public.clinic_review_inbox() from public, anon; grant execute on function public.clinic_review_inbox() to authenticated;`;
async function boot({ mig = true } = {}) {
  const db = new PGlite(); await db.exec(SCHEMA);
  for (const f of R('tests/fixtures/finance-branch-scope-c-functions-live.sql').split('\n-- ---\n')) await db.exec(f);
  for (const f of R('tests/fixtures/finance-branch-scope-h3-functions-live.sql').replace(/\n$/, '').split('\n-- ---\n')) await db.exec(f);
  await db.exec(`create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.entries for each row execute function clinic_finance.stamp_branch();
    create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.lines for each row execute function clinic_finance.stamp_branch();`);
  for (const f of ['20261210430000_finance_branch_scope_c', '20261210700000_finance_branch_scope_h2', '20261210800000_finance_branch_scope_h3']) await db.exec(R('supabase/migrations/' + f + '.sql'));
  await db.exec(EXTRA);
  if (mig) await db.exec(R('supabase/migrations/20261222180000_month_depreciation.sql'));
  const as = async (who, sql, params) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, params)).rows; } catch (e) { await db.exec('rollback').catch(() => {}); throw e; } finally { await db.query("select set_config('test.me','',false)"); } };
  const call = async (who, action, p = {}) => (await as(who, 'select public.clinic_finance_month_depreciation($1,$2::jsonb) v', [action, JSON.stringify(p)]))[0].v;
  const cmd = async (who, action, payload, token) => (await as(who, 'select public.clinic_finance_business_command($1,$2::jsonb,$3::uuid) v', [action, JSON.stringify(payload), token || null]))[0].v;
  const inbox = async who => (await as(who, 'select public.clinic_review_inbox() v'))[0].v;
  const rows = async (sql, params) => (await db.query(sql, params)).rows, one = async (sql, params) => Object.values((await rows(sql, params))[0])[0];
  const mon = async k => one(`select to_char(date_trunc('month', now()) + make_interval(months => $1), 'YYYY-MM-DD')`, [k]);
  let seq = 100;
  const asset = async (name, cost, residual, months, start, o = {}) => { const id = U(++seq);
    await as(o.branch === ZM ? ZACC : ACC, `insert into clinic_finance.business_requests(id, kind, subject, reference, amount, payload, created_by, token, status, branch_id) values ($1,'asset',$2,$3,$4,$5::jsonb,$6,gen_random_uuid(),'approved',$7)`,
      [id, name, 'AST-' + seq, cost, JSON.stringify({ months, residual, start, method: 'straight', ...(o.type ? { asset_type: o.type } : {}), ...(o.elapsed ? { opening_elapsed: o.elapsed, opening_accumulated: o.accumulated } : {}) }), SA, o.branch || SONO]); return id; };
  return { db, as, call, cmd, inbox, rows, one, mon, asset, tok: () => U(++seq) };
}
module.exports = { boot, U, SONO, ZM, SA, FM, ACC, ZACC, REC, SA2 };
