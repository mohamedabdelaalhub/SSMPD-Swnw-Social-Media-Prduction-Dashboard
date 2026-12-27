-- A credit note («تخفيض السعر») on a PAID service cuts the referrer and the nurses too (readiness report, item 7, the other half of C1). DRAFT, on top of 20261227145000.
-- Cause: their shares followed invoices.credit_amount, which only holds the part of a note that lowered what was still due. On a paid service the note becomes the patient's credit, so nothing followed.
-- Now: both parts count, the cut is the same whether the patient had paid or not, and what was already paid out is collected from the coming dues (owner 2026-12-06).
-- Not changed: the performer's own cut and «المركز يتحمّل» (they have their own line in the approval), what the patient gets, the drawer. Old notes are not corrected:
-- supabase/ops/20261227_paid_credit_notes_count.sql counts them, read only.
-- Rollback: supabase/rollbacks/20261227146000_paid_credit_note_shares.rollback.sql — live dry run: tests/paid-credit-note-shares-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$
begin
  if to_regclass('clinic_reception.note_shares_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.order_shares_saved_defs') is null then raise exception 'طبّق «أنصبة الخدمة الملغية» (20261227145000) الأول'; end if;
end $$;

-- the bodies this file changes, exactly as they were
create table clinic_reception.note_shares_saved_defs(sig text primary key, def text not null, new_def text);
revoke all on clinic_reception.note_shares_saved_defs from public, anon, authenticated;
alter table clinic_reception.note_shares_saved_defs enable row level security;
-- never called: it ties this file to order_shares_sync, so the database refuses to take 20261227145000 back while the approval of a note still calls it
create function clinic_reception.note_shares_needs() returns void language sql begin atomic select clinic_reception.order_shares_sync(null, null, null); end;
revoke all on function clinic_reception.note_shares_needs() from public, anon, authenticated;

do $$
declare z record; d text; f regprocedure;
begin
  for z in select * from (values
      -- the part of a note that became the patient's credit counts like the part that lowered what is due (invoices.credit_amount holds the second one only)
      ('clinic_reception.order_shares(uuid)', $a$(coalesce(i.credit_amount, 0) + coalesce($a$,
       $b$(coalesce(i.credit_amount, 0) + coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2150'
              where j.workspace_id = o.workspace_id and j.source = 'credit_note_credit' and j.dimensions->>'invoice_id' = i.id::text), 0) + coalesce($b$),
      -- a share that was paid out before the note: what is over the new share is collected from the coming dues, as in a cancellation
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$if o.status = 'cancelled' and p_parties is null and s.party <> 'performer' then$a$,
       $b$if (o.status = 'cancelled' and p_parties is null or p_request is not null) and s.party <> 'performer' then$b$),
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$'نصيب اتصرف في خدمة اتلغت — يتخصم من اللي جاي'$a$,
       $b$case when o.status = 'cancelled' then 'نصيب اتصرف في خدمة اتلغت — يتخصم من اللي جاي' else 'نصيب اتصرف في خدمة سعرها قل — الزيادة تتخصم من اللي جاي' end$b$),
      -- the approval of a note calls the one function, after both of its money lines
      ('clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$  -- A financial credit never fabricates a stock return$a$,
       $b$  if i.order_id is not null then perform clinic_reception.order_shares_sync(i.order_id,r.id,array['referrer','home_nurse','unit_nurse']);end if;
  -- A financial credit never fabricates a stock return$b$)) v(sig, a, b) loop
    f := to_regprocedure(z.sig); if f is null then raise exception 'ناقص: %', z.sig; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, z.a, ''))) / length(z.a) <> 1 then raise exception 'نقطة الربط اتغيّرت: %', z.sig; end if;
    insert into clinic_reception.note_shares_saved_defs(sig, def) values (z.sig, d) on conflict (sig) do nothing;
    execute replace(d, z.a, z.b);
    update clinic_reception.note_shares_saved_defs set new_def = pg_get_functiondef(f) where sig = z.sig;
  end loop;
end $$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
