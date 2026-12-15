-- READ-ONLY: who filed and who approved the existing employment contracts, and how (Main 2026-12-15, before deciding how
-- EMP-000014's contract is filed). No writes; ends in ROLLBACK. No salaries are printed.
-- For every kind='employment' request: maker (created_by) and checker (reviewed_by) as admin name / role / system flag /
-- whether that admin has a real login and when it last signed in; created_at and the review time from clinic_finance.audit;
-- the time gap between consecutive filings (seconds apart = a script or a bulk session); and every audit row on the request.
-- Repo check (done by Finance 5): no migration or backfill in the repository inserts employment contracts, so any contract
-- was filed through public.clinic_finance_business_command (RPC, which stamps created_by = the caller's own login) or by
-- direct SQL on the server outside the repository — the audit rows below tell which.
begin;
set transaction read only;

with c as (
  select b.id, b.subject, b.reference, b.status, b.created_at, b.created_by, b.reviewed_by, b.review_note, b.token,
         b.payload->>'employee_name' employee, b.payload->>'note' note,
         lag(b.created_at) over (order by b.created_at) prev_at
  from clinic_finance.business_requests b where b.kind = 'employment'
), who as (
  select a.id, a.name, a.role, a.email, a.active, coalesce(a.is_system_identity, false) sys, a.user_id,
         u.last_sign_in_at, u.created_at login_created
  from public.admins a left join auth.users u on u.id = a.user_id
)
select c.subject, c.employee, c.status, c.created_at,
       round(extract(epoch from c.created_at - c.prev_at))::bigint secs_after_previous,
       jsonb_build_object('name', m.name, 'role', m.role, 'system', m.sys, 'has_login', m.user_id is not null,
         'email_domain', split_part(m.email, '@', 2), 'last_sign_in', m.last_sign_in_at) maker,
       jsonb_build_object('name', r.name, 'role', r.role, 'system', r.sys, 'has_login', r.user_id is not null,
         'email_domain', split_part(r.email, '@', 2), 'last_sign_in', r.last_sign_in_at) checker,
       c.created_by = c.reviewed_by same_person,
       c.note request_note, c.review_note,
       (select coalesce(jsonb_agg(jsonb_build_object('at', to_jsonb(x)->>'created_at', 'action', x.action,
                 'actor', (select name from public.admins where id = x.actor), 'detail', to_jsonb(x)->'detail', 'row', to_jsonb(x) - 'actor' - 'entity_id') order by to_jsonb(x)->>'created_at'), '[]')
          from clinic_finance.audit x where x.entity_id = c.id) audit_rows
from c left join who m on m.id = c.created_by left join who r on r.id = c.reviewed_by
order by c.created_at;

-- summary: distinct makers / checkers
select 'maker' side, a.name, a.role, coalesce(a.is_system_identity, false) system_identity, count(*) contracts,
       min(b.created_at) first_at, max(b.created_at) last_at
from clinic_finance.business_requests b join public.admins a on a.id = b.created_by where b.kind = 'employment' group by 1, 2, 3, 4
union all
select 'checker', a.name, a.role, coalesce(a.is_system_identity, false), count(*), min(b.created_at), max(b.created_at)
from clinic_finance.business_requests b join public.admins a on a.id = b.reviewed_by where b.kind = 'employment' group by 1, 2, 3, 4
order by 1, 5 desc;
rollback;
