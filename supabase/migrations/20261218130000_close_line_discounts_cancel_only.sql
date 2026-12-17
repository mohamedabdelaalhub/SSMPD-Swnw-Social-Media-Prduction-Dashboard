-- Hotfix of 20261218100000 (finance-audit R6, verified live by main 10): the trigger clinic_reception.close_line_discounts() closed a
-- PENDING discount whenever a waiting line stopped being 'ordered' — including when the service was COMPLETED, so the request would be
-- rejected «اتقفل — الخدمة اتلغت» and the patient billed full price. Live: 0 rows closed so far (no data repair).
-- Now it closes only when the line is CANCELLED, or its service is swapped while still waiting. Never on 'completed'.
-- Rollback: supabase/rollbacks/20261218130000_close_line_discounts_cancel_only.rollback.sql (restores the previous body exactly).
begin;
do $$ begin
  if to_regprocedure('clinic_reception.close_line_discounts()') is null then raise exception 'طبّق 20261218100000 أولًا'; end if;
  if to_regclass('clinic_reception.close_line_discounts_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.close_line_discounts_saved_defs(name text primary key, def text not null);
alter table clinic_reception.close_line_discounts_saved_defs enable row level security;
revoke all on clinic_reception.close_line_discounts_saved_defs from public, anon, authenticated;
insert into clinic_reception.close_line_discounts_saved_defs values ('close_line_discounts', pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure));

create or replace function clinic_reception.close_line_discounts() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  -- only a CANCELLED line, or a waiting line whose service was swapped; a completed line keeps its pending discount for review
  if old.status = 'ordered' and (new.status = 'cancelled' or (new.status = 'ordered' and new.service_id is distinct from old.service_id)) then
    update clinic_reception.discount_requests
       set status = 'rejected',
           review_note = case when new.status = 'ordered' then 'اتقفل — الخدمة اتغيّرت' else 'اتقفل — الخدمة اتلغت' end
     where order_id = new.id and status = 'pending';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.close_line_discounts() from public, anon, authenticated;

commit;
