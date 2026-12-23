-- A safe's expected cash = its live book, and a counted hand-over above the drawer's book needs a written reason (proposal, 2026-12-23).
-- Found: a shift copies the register's book into opening_book when it opens. An entry posted later on an EARLIER shift of the main safe (the
-- settlement of a cash case) never reached the shift that was open, so a count above the live book opened no case; the next shift opened
-- from the live book and the gap was gone. And until 20261218160000 nothing compared a hand-over with the drawer, so the same cash could be
-- handed over twice; since then a typed amount is refused above «المتاح», but a counted one was still accepted without a word.
--   1. safe_book_follow (after insert on lines): cash posted on an earlier shift of a register that carries its cash (the main safe, the
--      platform custody) moves opening_book of the later OPEN shift by the same amount. Logged.
--   2. safe_close_align (before a shift of such a register leaves 'open'): opening_book is set so that expected = the live book, whatever the
--      cause of the gap. Logged. safe_close_case (after): counted <> live book always opens a case, on every way of closing.
--   3. handover_expected: a COUNTED amount above what the drawer holds needs a reason (5 letters) in the note that every hand-over form
--      already has; the message says how much is in the book and how much is over. A real surplus still goes through with its reason and its
--      own difference (owner 2026-12-18), and somebody else still receives it. Typed amounts: refused as before.
-- Closed shifts, cases and entries are not changed. Nothing is posted.
-- Rollback: supabase/rollbacks/20261223236000_safe_live_book.rollback.sql — live dry-run: tests/safe-live-book-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.handover_expected()') is null or to_regprocedure('clinic_finance.shift_available(uuid)') is null
     or to_regprocedure('clinic_finance.treasury_balance(uuid)') is null or to_regprocedure('clinic_finance.is_cash_account(text)') is null then
    raise exception 'طبّق فرق كل تسليم (20261218160000) الأول'; end if;
end $$;

-- registers whose cash stays in them from one shift to the next (every other collection drawer opens at 0, 20261218010000)
create function clinic_finance.carries_cash(p_register uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v boolean;
begin
  select r.treasury_kind = 'main' into v from clinic_finance.registers r where r.id = p_register;
  if not coalesce(v, false) and to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into v using p_register;
  end if;
  return coalesce(v, false);
end $$;
revoke all on function clinic_finance.carries_cash(uuid) from public, anon, authenticated;

create function clinic_finance.safe_book_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_finance.entries%rowtype; s clinic_finance.shifts%rowtype; t record; v numeric := new.debit - new.credit;
begin
  if v = 0 or not clinic_finance.is_cash_account(new.account) then return null; end if;
  select * into e from clinic_finance.entries where id = new.entry_id;
  if e.shift_id is null then return null; end if;
  select * into s from clinic_finance.shifts where id = e.shift_id;
  if s.status = 'open' or not clinic_finance.carries_cash(s.register_id) then return null; end if;
  for t in update clinic_finance.shifts x set opening_book = x.opening_book + v
            where x.register_id = s.register_id and x.status = 'open' and x.id <> s.id and x.opened_at >= s.opened_at returning x.id, x.opening_book loop
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), e.created_by), 'safe_opening_moved', t.id,
      jsonb_build_object('amount', v, 'opening_book', t.opening_book, 'entry_id', e.id, 'source', e.source, 'on_shift', s.id));
  end loop;
  return null;
end $$;
revoke all on function clinic_finance.safe_book_follow() from public, anon, authenticated;
create trigger zz_safe_book_follow after insert on clinic_finance.lines for each row execute function clinic_finance.safe_book_follow();

create function clinic_finance.safe_close_align() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare own numeric; book numeric;
begin
  if old.status <> 'open' or new.status = 'open' or not clinic_finance.carries_cash(new.register_id) then return new; end if;
  select coalesce(sum(l.debit - l.credit), 0) into own from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
   where e.shift_id = new.id and clinic_finance.is_cash_account(l.account);
  book := clinic_finance.treasury_balance(new.register_id) - own;
  if new.opening_book is distinct from book then
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), new.cashier_id), 'safe_opening_aligned', new.id,
      jsonb_build_object('from', new.opening_book, 'to', book));
    new.opening_book := book;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.safe_close_align() from public, anon, authenticated;
create trigger ab_safe_close_align before update of status on clinic_finance.shifts for each row execute function clinic_finance.safe_close_align();

create function clinic_finance.safe_close_case() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v numeric;
begin
  if old.status <> 'open' or new.status = 'open' or new.counted is null or not clinic_finance.carries_cash(new.register_id) then return null; end if;
  v := new.counted - clinic_finance.shift_cash(new.id);
  if v <> 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (new.id, v) on conflict (shift_id) do nothing; end if;
  return null;
end $$;
revoke all on function clinic_finance.safe_close_case() from public, anon, authenticated;
create trigger ab_safe_close_case after update of status on clinic_finance.shifts for each row execute function clinic_finance.safe_close_case();

create table clinic_finance.safe_live_book_saved_defs (name text primary key, def text not null);
alter table clinic_finance.safe_live_book_saved_defs enable row level security;
revoke all on clinic_finance.safe_live_book_saved_defs from public, anon, authenticated;
do $$
declare d text := pg_get_functiondef('clinic_finance.handover_expected()'::regprocedure);
  a constant text := $a$  if new.counts is not null then
    new.expected_amount := greatest(avail, 0);$a$;
  b constant text := $b$  if new.counts is not null then
    -- a counted amount above the drawer's book needs a written reason (20261223236000): the note of the hand-over, or of the shift it ends
    if new.amount > greatest(avail, 0) + 0.001 and length(btrim(coalesce(case when tg_table_name = 'peer_handovers' then to_jsonb(new)->>'note' end,
         (select s.note from clinic_finance.shifts s where s.id = new.from_shift and s.ended_at is not null), ''))) < 5 then
      raise exception 'الدرج فيه % ج.م حسب الدفاتر، وانت بتسلّم % (زيادة %). راجع لو المبلغ ده اتسلّم قبل كده. لو الزيادة حقيقية اكتب سببها في الملاحظة وسلّم تاني',
        greatest(avail, 0), new.amount, new.amount - greatest(avail, 0) using hint = 'over_book';
    end if;
    new.expected_amount := greatest(avail, 0);$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في handover_expected اتغيّرت (md5 %)', md5(d); end if;
  insert into clinic_finance.safe_live_book_saved_defs values ('handover_expected', d);
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.handover_expected() from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
