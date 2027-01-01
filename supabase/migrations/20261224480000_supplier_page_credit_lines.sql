-- 20261224480000_supplier_page_credit_lines — «صفحة المورد» shows a maintenance invoice or a device recorded «آجل على المورد» as an open invoice with what is left on it.
-- (part of the order of 2026-12-25 «وجهّز مسودة تخلّي فاتورة الصيانة أو الجهاز بالأجل تتسدد من الدرج»). Until now it sat in the "what else moved the balance" lines.
-- Needs 20261224400000 (the page) and 20261224470000 (supplier_credit_rows). The balance does not move: the amount goes from «other» to «lines».
-- Rollback: supabase/rollbacks/20261224480000_supplier_page_credit_lines.rollback.sql — live dry-run: tests/supplier-page-credit-lines-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.supplier_line_rows()') is null or to_regprocedure('clinic_finance.supplier_credit_rows()') is null then raise exception 'طبّق 20261224400000 و20261224470000 الأول'; end if;
end $$;
create table clinic_finance.supplier_page_credit_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_page_credit_saved_defs enable row level security;
revoke all on clinic_finance.supplier_page_credit_saved_defs from public, anon, authenticated;
do $do$
declare f record; r record; d text; n int; o oid;
begin
  create temp table page_credit_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into page_credit_patch(fn, n, a, b) values
    ('clinic_finance.supplier_line_rows()', 1, $a$where o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
$a$, $b$where o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
  union all
  select k.supplier_id, k.id, k.kind, k.label, k.day, k.total, 0, k.paid, k.reserved, k.total - k.paid, null, false, '' from clinic_finance.supplier_credit_rows() k
$b$),
    ('clinic_finance.supplier_page(uuid)', 1, $a$or (x.kind = 'charge' and x.label not like 'شيك مرتد%'$a$, $b$or (x.kind = 'charge' and x.label not like 'شيك مرتد%' and not exists (select 1 from clinic_finance.supplier_credit_rows() k where k.supplier_id = s.id
             and x.label in ('أصل ثابت على الحساب — ' || k.label, 'مصروف على الحساب — ' || k.label))$b$),
    ('clinic_finance.supplier_page(uuid)', 1, $a$coalesce(z.receipt_id, z.opening_id) = l.id$a$, $b$coalesce(z.receipt_id, z.opening_id, z.choice_id) = l.id$b$),
    ('clinic_finance.supplier_page(uuid)', 3, $a$coalesce(r.reference, 'الرصيد الافتتاحي')$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(z.choice_id), 'الرصيد الافتتاحي')$b$);
  for f in select distinct p.fn from page_credit_patch p loop
    o := to_regprocedure(f.fn); d := pg_get_functiondef(o); insert into clinic_finance.supplier_page_credit_saved_defs(name, def) values (f.fn, d);
    for r in select * from page_credit_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.supplier_page_credit_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = o) where s.name = f.fn;
  end loop;
  drop table page_credit_patch;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
