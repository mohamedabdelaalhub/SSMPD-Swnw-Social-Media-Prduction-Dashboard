-- Live dry-run for 20261202250000_platform_cut_kashf_only.sql. ONE transaction ending in ROLLBACK, run as postgres. Reads only
-- (no RPC writes, no patient names): the platform share before / after on the latest executed platform كشف and استشارة orders, and
-- this month's «حسابات آخر الشهر» lines per platform before / after — the استشارة visits that drop out are counted.
--   P1 latest live completed platform كشف order: platform_cut before = after (25%)
--   P2 latest live completed platform استشارة order: platform_cut before 25% → after 0
--   P3 this month, per platform: lines / amount owed before and after; the difference = the استشارة visits only
--   P4 this month: استشارة visits from platforms already executed (their doctor fee was taken with the cut — not changed by this file)
begin;
set local lock_timeout = '5s';
create temp table pk_live(n serial, step text, expected text, actual text, ok boolean);
create temp table pk_before as
  select p.key party, l.description, l.amount, clinic_reception.consult_kind(l.description) kind
    from clinic_finance.month_end_parties p,
         lateral clinic_finance.month_end_lines(p.key, date_trunc('month', now() at time zone 'Africa/Cairo')::date,
                                                (date_trunc('month', now() at time zone 'Africa/Cairo') + interval '1 month - 1 day')::date) l
   where p.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and p.percent is not null;
create temp table pk_orders as
  select distinct on (kind) kind, o.id, round(coalesce(o.net_revenue, o.price * o.quantity * (1 - o.discount / 100)), 2) net
    from clinic_reception.orders o
    join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id and a.service_id = o.service_id
    join clinic_reception.services s on s.id = o.service_id
    join clinic_finance.month_end_parties q on q.key = a.source and q.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and q.percent is not null,
    lateral (select clinic_reception.consult_kind(s.name) kind) k
   where o.status = 'completed' and coalesce(a.discount_kind, '') <> 'vezeeta' and k.kind in ('K', 'S')
   order by kind, o.completed_at desc nulls last;
alter table pk_orders add column before numeric;
update pk_orders set before = clinic_reception.platform_cut(id, net);
-- >>> BEGIN migration body <<<
-- Platform share on «كشف» only (owner 2026-12-02: «نسبة المنصة بتتخصم من الكشف فقط، لا بتتخصم من جلسات ولا بتتخصم من استشارة او
-- متابعة، هي من الكشف فقط»). Until now the platform branch counted a booked service whose clinic_reception.consult_kind is K (كشف) OR
-- S (استشارة); from now on K only. Sessions and متابعة were already excluded. Three places carry that rule, each patched in ONE
-- place (exact text checked once, previous definition saved in clinic_reception.auto_time_saved_defs):
--   * clinic_reception.platform_cut(order, net)  — the platform share taken off the doctor's fee first (20261126200000)
--   * clinic_finance.month_end_lines(party, ...) — «حسابات آخر الشهر» / period audit: what the centre owes the platform (20261126180000)
--   * clinic_finance.ec_claim_audit(claim)       — «مطالبات المنصات»: the platform's own visits that are not in its claim (20261201150000)
-- Not retroactive: orders already executed keep the fee they got, and period audits already requested / approved keep their frozen
-- figure. A استشارة from a platform executed from now on: doctor fee on the full net, and nothing owed to the platform for it.
-- Rollback: supabase/rollbacks/20261202250000_platform_cut_kashf_only.rollback.sql
set local lock_timeout = '5s';

do $$ declare k text; f regprocedure; d text;
  a constant text := $a$coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S')$a$;
  b constant text := $b$coalesce(clinic_reception.consult_kind(s.name), '') = 'K'$b$;
begin
  if to_regclass('clinic_reception.auto_time_saved_defs') is null then raise exception 'جدول النسخ المحفوظة غير موجود'; end if;
  if exists (select 1 from clinic_reception.auto_time_saved_defs where name like '%_before_kashf_only') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach k in array array['clinic_reception.platform_cut(uuid,numeric)', 'clinic_finance.month_end_lines(text,date,date)', 'clinic_finance.ec_claim_audit(uuid)'] loop
    f := to_regprocedure(k);
    if f is null then raise exception 'الدالة % غير موجودة', k; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'شرط الكشف/الاستشارة في % مش النسخة المتوقعة (md5 %)', k, md5(d); end if;
    insert into clinic_reception.auto_time_saved_defs values (split_part(split_part(k, '(', 1), '.', 2) || '_before_kashf_only', d);
    execute replace(d, a, b);
  end loop;
end $$;
revoke all on function clinic_reception.platform_cut(uuid, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_lines(text, date, date) from public, anon, authenticated;
revoke all on function clinic_finance.ec_claim_audit(uuid) from public, anon, authenticated;
-- >>> END migration body <<<
do $$ declare r record; aft numeric; bn int; ba numeric; an int; aa numeric; sn int; sa numeric; begin
  for r in select * from pk_orders order by kind loop
    aft := clinic_reception.platform_cut(r.id, r.net);
    if r.kind = 'K' then
      insert into pk_live(step, expected, actual, ok) values ('P1 platform كشف (net ' || r.net || ')', 'unchanged ' || r.before, aft::text, aft = r.before and r.before > 0);
    else
      insert into pk_live(step, expected, actual, ok) values ('P2 platform استشارة (net ' || r.net || ')', r.before || ' → 0', aft::text, aft = 0);
    end if;
  end loop;
  if not exists (select 1 from pk_orders where kind = 'S') then insert into pk_live(step, expected, actual, ok) values ('P2 platform استشارة', 'an order', 'none executed on live — nothing to compare', true); end if;
  for r in select key party from clinic_finance.month_end_parties where key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and percent is not null order by key loop
    select count(*), coalesce(sum(amount), 0) into bn, ba from pk_before where party = r.party;
    select count(*), coalesce(sum(amount), 0) into sn, sa from pk_before where party = r.party and kind = 'S';
    select count(*), coalesce(sum(l.amount), 0) into an, aa from clinic_finance.month_end_lines(r.party, date_trunc('month', now() at time zone 'Africa/Cairo')::date,
           (date_trunc('month', now() at time zone 'Africa/Cairo') + interval '1 month - 1 day')::date) l;
    insert into pk_live(step, expected, actual, ok) values ('P3 ' || r.party || ' this month',
      'before ' || bn || ' visits / ' || ba || ' − استشارة ' || sn || ' / ' || sa, 'after ' || an || ' / ' || aa, an = bn - sn and aa = ba - sa);
  end loop;
  insert into pk_live(step, expected, actual, ok)
    select 'P4 استشارة from platforms this month (already executed)', 'info', count(*) || ' visits · platform share counted ' || coalesce(sum(amount), 0), true from pk_before where kind = 'S';
end $$;
select step, expected, actual, ok from pk_live order by n;
rollback;
