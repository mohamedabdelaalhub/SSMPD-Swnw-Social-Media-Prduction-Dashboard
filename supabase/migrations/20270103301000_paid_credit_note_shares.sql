-- A credit note («تخفيض السعر») on a PAID service cuts the referrer and the nurses too (readiness report, item 7, the other half of C1), on top of 20270103300000.
-- Cause: their shares followed invoices.credit_amount, which only holds the part of a note that lowered what was still due. On a paid service the note becomes the patient's credit, so nothing followed.
-- Now: both parts count, the cut is the same whether the patient had paid or not, and what was already paid out is collected from the coming dues (owner 2026-12-06).
-- Two notes leave them as they are, as today: a note on the materials of the service (it does not cut the performer either), and a settlement where the centre bears the fees («المركز يتحمّل»).
-- Whether that answer covers the performer only is a question for the financial manager: clinic_reception.share_settings.others_cut_when_centre_bears, false = today's way.
-- Not changed: the performer's own cut (it has its own line in the approval), what the patient gets, the drawer. Old notes are not corrected:
-- supabase/ops/20270103_paid_credit_notes_count.sql counts them, read only.
-- Rollback: supabase/rollbacks/20270103301000_paid_credit_note_shares.rollback.sql — live dry run: tests/paid-credit-note-shares-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$
begin
  if to_regclass('clinic_reception.note_shares_saved_defs') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regclass('clinic_reception.order_shares_saved_defs') is null then raise exception 'طبّق أولًا «أنصبة الخدمة الملغاة» (20270103300000)'; end if;
end $$;

-- the bodies this file changes, exactly as they were
create table clinic_reception.note_shares_saved_defs(sig text primary key, def text not null, new_def text);
revoke all on clinic_reception.note_shares_saved_defs from public, anon, authenticated;
alter table clinic_reception.note_shares_saved_defs enable row level security;
-- «المركز يتحمّل» in a settlement: false (today) = the referrer and the nurses keep their share too; true = they are cut with the price and only the performer's fee is borne by the centre
create table clinic_reception.share_settings(id boolean primary key default true check (id), others_cut_when_centre_bears boolean not null default false);
insert into clinic_reception.share_settings default values;
revoke all on clinic_reception.share_settings from public, anon, authenticated;
alter table clinic_reception.share_settings enable row level security;
-- never called: it ties this file to order_shares_sync, so the database refuses to take 20270103300000 back while the approval of a note still calls it
create function clinic_reception.note_shares_needs() returns void language sql begin atomic select clinic_reception.order_shares_sync(null, null, null); end;
revoke all on function clinic_reception.note_shares_needs() from public, anon, authenticated;

do $$
declare z record; d text; f regprocedure;
begin
  for z in select * from (values
      -- the part of a note that became the patient's credit counts like the part that lowered what is due (invoices.credit_amount holds the second one only)
      ('clinic_reception.order_shares(uuid)', $a$(coalesce(i.credit_amount, 0) + coalesce($a$,
       $b$(coalesce(i.credit_amount, 0) + coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2150'
              where j.workspace_id = o.workspace_id and j.source = 'credit_note_credit' and j.dimensions->>'invoice_id' = i.id::text
                and not exists (select 1 from clinic_reception.requests q where q.id = j.source_id and (q.payload->>'scope' = 'materials'
                  or q.payload#>>'{settlement,fee_policy}' = 'center' and not coalesce((select g.others_cut_when_centre_bears from clinic_reception.share_settings g), false)))), 0) + coalesce($b$),
      -- a share that was paid out before the note: what is over the new share is collected from the coming dues, as in a cancellation
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$if o.status = 'cancelled' and p_parties is null and s.party <> 'performer' then$a$,
       $b$if (o.status = 'cancelled' and p_parties is null or p_request is not null) and s.party <> 'performer' then$b$),
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$'نصيب صُرف في خدمة أُلغيت — يُخصم من المستحقات القادمة'$a$,
       $b$case when o.status = 'cancelled' then 'نصيب صُرف في خدمة أُلغيت — يُخصم من المستحقات القادمة' else 'نصيب صُرف في خدمة خُفّض سعرها — تُخصم الزيادة من المستحقات القادمة' end$b$),
      -- the approval of a note calls the one function, after both of its money lines
      ('clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$  -- A financial credit never fabricates a stock return$a$,
       $b$  if i.order_id is not null then perform clinic_reception.order_shares_sync(i.order_id,r.id,array['referrer','home_nurse','unit_nurse']);end if;
  -- A financial credit never fabricates a stock return$b$)) v(sig, a, b) loop
    f := to_regprocedure(z.sig); if f is null then raise exception 'ناقص: %', z.sig; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, z.a, ''))) / length(z.a) <> 1 then raise exception 'تغيّرت نقطة الربط: %', z.sig; end if;
    insert into clinic_reception.note_shares_saved_defs(sig, def) values (z.sig, d) on conflict (sig) do nothing;
    execute replace(d, z.a, z.b);
    update clinic_reception.note_shares_saved_defs set new_def = pg_get_functiondef(f) where sig = z.sig;
  end loop;
end $$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
