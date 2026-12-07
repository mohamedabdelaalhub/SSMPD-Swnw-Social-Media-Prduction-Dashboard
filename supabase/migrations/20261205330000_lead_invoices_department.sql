-- «الفواتير المسجّلة يدويًا»: no more «غير معروف» / «غير محدد» when the system knows (owner 2026-12-04, answers in the reception chat:
-- «عايز الاتنين يبقوا ظاهرين» (the employee AND who uploaded), «تمام» (department required on new uploads),
-- «موافق بس يبقي بدون تعارض» (fill the old ones without touching what other reports read)).
-- Why they were unknown: the dashboard grouped by leads.booked_by and leads.requested_department, which are empty on ~190 old
-- leads, while every invoice knows its uploader (all 193 were uploaded by one page manager) and 191 have a service name.
--   * new columns public.lead_invoices.department text and public.lead_invoices.credited_to uuid (the customer-service employee the
--     invoice counts for). leads.booked_by / requested_department are NOT touched — nothing else changes («بدون تعارض»).
--   * public.lead_service_department(text): service name → department. Arabic folding (أ/إ/آ→ا, ة→ه, ى→ي, tashkeel, spaces), then
--     1) exact name of a live reception service → its department; 2) a keyword root (ليزر/هايفو, جلد, مخ/اعصاب, باطن, انف/اذن, تحاليل/
--     معمل, نسا, نفس, تغذي, علاج طبيعي, اسنان, اطفال, عظام, رمد/عيون, قلب) → the live catalog department containing that root, else the
--     root's own label; 3) null.
--   * public.lead_invoice_employee(lead): coalesce(lead.booked_by, the employee of the lead's LAST real customer-service attempt,
--     lead.assigned_to) — system lines («حجز: …», «حجز تلقائي…», «الاستقبال اتصل…», «تمت الخدمة…», messenger summaries) don't count.
--   * BEFORE INSERT trigger on lead_invoices fills department (the uploader's choice, else the lead's requested_department, else the
--     service name) and credited_to (else lead_invoice_employee) — so new invoices are never unknown even before the edge sends it.
--   * public.leads_dashboard_kpis (20261205320000) groups by credited_to (fallback booked_by → «غير معروف») and shows «رفعها» (the
--     uploader) next to each employee; departments by lead_invoices.department (fallback requested_department → «غير محدد»).
-- The old rows are filled by supabase/backfills/20261205330000_lead_invoices_department_backfill.sql (ROLLBACK by default).
-- Rollback: supabase/rollbacks/20261205330000_lead_invoices_department.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.leads_dashboard_kpis(date,date)') is null then raise exception 'طبّق 20261205320000 (داشبورد الليدز على الفترة) الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'lead_invoices' and column_name = 'credited_to') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.lead_invoices add column department text, add column credited_to uuid references public.admins(id);

create function public.lead_text_fold(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select regexp_replace(translate(lower(coalesce(p, '')), 'أإآةىـ', 'اااهي'), '[ً-ٰٟ[:space:]]+', '', 'g')
$$;

create function public.lead_service_department(p_service text) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f text := public.lead_text_fold(p_service); d text; r record;
begin
  if f = '' then return null; end if;
  select s.department into d from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
   where public.lead_text_fold(s.name) = f and nullif(trim(s.department), '') is not null
   group by s.department order by count(*) desc limit 1;
  if d is not null then return d; end if;
  for r in select * from (values
      (1, array['ليزر', 'هايفو', 'تجميل'], 'ليزر', 'الليزر'), (2, array['جلد'], 'جلد', 'جلدية'), (3, array['مخ', 'اعصاب'], 'اعصاب', 'مخ وأعصاب'),
      (4, array['باطن'], 'باطن', 'باطنة'), (5, array['انف', 'اذن', 'حنجر'], 'انف', 'أنف وأذن'), (6, array['تحاليل', 'معمل'], 'معمل', 'المعمل'),
      (7, array['نسا', 'ولاده'], 'نسا', 'نسا وتوليد'), (8, array['نفسي', 'نفسيه'], 'نفس', 'نفسية'), (9, array['تغذي'], 'تغذي', 'تغذية'),
      (10, array['علاجطبيعي', 'طبيعي'], 'طبيعي', 'علاج طبيعي'), (11, array['اسنان'], 'اسنان', 'أسنان'), (12, array['اطفال'], 'اطفال', 'أطفال'),
      (13, array['عظام'], 'عظام', 'عظام'), (14, array['رمد', 'عيون'], 'عيون', 'رمد'), (15, array['قلب'], 'قلب', 'قلب')) v(o, roots, cat_root, label)
    order by o loop
    if exists (select 1 from unnest(r.roots) x where position(x in f) > 0) then
      select s.department into d from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
       where position(r.cat_root in public.lead_text_fold(s.department)) > 0
       group by s.department order by count(*) desc limit 1;
      return coalesce(d, r.label);
    end if;
  end loop;
  return null;
end $$;

create function public.lead_invoice_employee(p_lead uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(l.booked_by,
    (select t.employee_id from public.lead_attempts t
      where t.lead_id = l.id and t.employee_id is not null
        and (exists (select 1 from public.admins ad where ad.id = t.employee_id and ad.role = 'customer_service')
             or exists (select 1 from public.admin_extra_roles e where e.admin_id = t.employee_id and e.role = 'customer_service'))
        and coalesce(t.notes, '') not like 'حجز: %' and coalesce(t.notes, '') not like 'حجز تلقائي من الاستقبال%'
        and coalesce(t.notes, '') not like 'الاستقبال اتصل%' and coalesce(t.notes, '') not like 'تمت الخدمة في الاستقبال%'
        and coalesce(t.notes, '') not like '[ملخص آلي%'
      order by t.attempt_date desc limit 1),
    l.assigned_to)
  from public.leads l where l.id = p_lead
$$;
revoke all on function public.lead_service_department(text), public.lead_invoice_employee(uuid) from public, anon;
grant execute on function public.lead_service_department(text), public.lead_invoice_employee(uuid) to authenticated;
revoke all on function public.lead_text_fold(text) from public, anon;
grant execute on function public.lead_text_fold(text) to authenticated;

create function public.lead_invoices_fill() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  new.department := coalesce(nullif(trim(new.department), ''),
                             (select nullif(trim(l.requested_department), '') from public.leads l where l.id = new.lead_id),
                             public.lead_service_department(new.service_name));
  new.credited_to := coalesce(new.credited_to, public.lead_invoice_employee(new.lead_id));
  return new;
end $$;
revoke all on function public.lead_invoices_fill() from public, anon, authenticated;
create trigger lead_invoices_fill before insert on public.lead_invoices for each row execute function public.lead_invoices_fill();

-- the dashboard reads the new columns (anchored patch of the live definition, same mechanism as 20261205300000)
create or replace function pg_temp.li_patch(p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $p$
declare def text := pg_get_functiondef(p_fn); i int; n int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(def) - length(replace(def, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]);
    if n <> 1 then raise exception 'مقطع % من % موجود % مرة (المتوقع 1)؛ الدالة اتغيرت', i, p_fn, n; end if;
    def := replace(def, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute def;
end $p$;
select pg_temp.li_patch('public.leads_dashboard_kpis(date,date)', array[
  $q$    select i.amount, nullif(trim(ld.requested_department), '') dept, ld.booked_by$q$,
  $q$    select i.amount, coalesce(nullif(trim(i.department), ''), nullif(trim(ld.requested_department), '')) dept, coalesce(i.credited_to, ld.booked_by) booked_by, i.uploaded_by$q$,
  $q$    'income_by_employee', coalesce((select jsonb_agg(jsonb_build_object('employee_id', e.booked_by,
         'employee_name', case when e.booked_by is null then 'غير معروف' else coalesce(ad.name, '—') end,
         'invoices_count', e.n, 'total', case when money then e.total end) order by e.total desc nulls last, e.n desc)
       from (select booked_by, count(*) n, sum(amount) total from inv group by booked_by) e left join public.admins ad on ad.id = e.booked_by), '[]'::jsonb),$q$,
  $q$    'income_by_employee', coalesce((select jsonb_agg(jsonb_build_object('employee_id', e.booked_by,
         'employee_name', case when e.booked_by is null then 'غير معروف' else coalesce(ad.name, '—') end,
         'uploaded_by_name', (select string_agg(distinct coalesce(up.name, '—'), '، ') from inv x join public.admins up on up.id = x.uploaded_by where x.booked_by is not distinct from e.booked_by),
         'invoices_count', e.n, 'total', case when money then e.total end) order by e.total desc nulls last, e.n desc)
       from (select booked_by, count(*) n, sum(amount) total from inv group by booked_by) e left join public.admins ad on ad.id = e.booked_by), '[]'::jsonb),$q$]);

notify pgrst, 'reload schema';
commit;
