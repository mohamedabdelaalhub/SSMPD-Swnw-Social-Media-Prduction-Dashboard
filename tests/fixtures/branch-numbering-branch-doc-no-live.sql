CREATE OR REPLACE FUNCTION public.branch_doc_no(p_branch uuid, p_kind text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare b record; v text; y int := extract(year from (now() at time zone 'Africa/Cairo'))::int; n bigint;
begin
  select * into b from clinic_finance.branch_list where id = coalesce(p_branch, public.default_branch_id());
  if not found then raise exception 'الفرع غير موجود'; end if;
  if b.is_default and to_regprocedure('clinic_reception.next_doc_no(text)') is not null then
    execute 'select clinic_reception.next_doc_no($1)' into strict v using p_kind; return v; end if;
  if b.doc_prefix is null then raise exception 'الفرع ده لسه ملوش ترقيم فواتير'; end if;
  insert into public.branch_doc_counters(branch_id, kind, year, last) values (b.id, p_kind, y, 1)
    on conflict (branch_id, kind, year) do update set last = public.branch_doc_counters.last + 1 returning last into n;
  return b.doc_prefix || '-' || p_kind || '-' || y || '-' || lpad(n::text, 6, '0');
end $function$
