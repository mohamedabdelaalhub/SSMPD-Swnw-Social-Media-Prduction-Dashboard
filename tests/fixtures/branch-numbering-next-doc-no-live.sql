CREATE OR REPLACE FUNCTION clinic_reception.next_doc_no(p_kind text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare y int := extract(year from (now() at time zone 'Africa/Cairo'))::int; n bigint;
begin
  insert into clinic_reception.doc_counters(kind, year, last) values (p_kind, y, 1)
    on conflict (kind, year) do update set last = clinic_reception.doc_counters.last + 1 returning last into n;
  return p_kind || '-' || y || '-' || lpad(n::text, 6, '0');
end $function$
