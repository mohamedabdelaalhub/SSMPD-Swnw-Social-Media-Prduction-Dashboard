-- A result of an outside laboratory goes back before its approval (check I-F08).
-- Before: once a file was recorded, the wrong paper or a critical value answered «لا» had one way only: to be approved. Returning, rejecting, recording again and cancelling were all refused.
-- Now «إرجاع النتيجة» with a reason, by the lab manager or his deputy, or by the one who recorded it: the order waits for its result again, and the right paper is recorded with its critical notice.
--   What was returned is kept with who, when, why and its file (lab_rad.outside_returns), and the paper leaves this order. The file itself stays in the patient's archive, where its usual review decides.
-- Unchanged: an approved result, who approves (never the one who recorded), the samples and their sending.
-- Rollback: supabase/rollbacks/20270101350000_outside_result_return.rollback.sql · PGlite: tests/outside-result-return-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regclass('lab_rad.outside_returns') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

create table lab_rad.outside_returns (                                          -- an arrival that was returned, as it was recorded; never changed
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null, arrival jsonb not null, arrived_at timestamptz not null, reason text not null check (length(btrim(reason)) between 3 and 500),
  returned_by uuid not null references public.admins(id), returned_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create index outside_returns_order on lab_rad.outside_returns(order_id, id desc);
alter table lab_rad.outside_returns enable row level security;
revoke all on lab_rad.outside_returns from public, anon, authenticated;
create trigger frozen before update or delete on lab_rad.outside_returns for each row execute function lab_rad.frozen();
-- an arrival leaves its place only after its copy is written, whoever writes
create function lab_rad.arrival_frozen() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' and exists (select 1 from lab_rad.outside_returns r where r.order_id = old.order_id and r.arrived_at = old.added_at and r.arrival = to_jsonb(old)) then return old; end if;
  raise exception 'السجل لا يُعدَّل ولا يُحذف';
end $$;
revoke all on function lab_rad.arrival_frozen() from public, anon, authenticated;
-- grant-decision: lab_rad.arrival_frozen
drop trigger frozen on lab_rad.outside_arrivals;
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.arrival_frozen();

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.lab_rad_outside_act$',
       $a$case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on')$a$,
       $b$case p_action when 'approve' then 'sign' when 'return' then 'view' else 'sample' end, 'lab_on')$b$),
      (2, '^public\.lab_rad_outside_act$',
       $a$  elsif p_action = 'approve' then
$a$,
       $b$  elsif p_action = 'return' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة ولا تُرجع'; end if;
    if not lab_rad.may(p_branch, 'sign') and not exists (select 1 from lab_rad.outside_arrivals where order_id = o.id and added_by = me) then raise exception 'يرجعها مدير المعمل أو نائبه، أو من سجّل وصولها' using errcode = '42501'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
    insert into lab_rad.outside_returns(branch_id, order_id, arrival, arrived_at, reason, returned_by) select branch_id, order_id, to_jsonb(a), a.added_at, left(btrim(p->>'reason'), 500), me from lab_rad.outside_arrivals a where a.order_id = o.id;
    delete from lab_rad.order_files f using lab_rad.outside_arrivals a where a.order_id = o.id and f.order_id = o.id and f.file_id = a.file_id;
    delete from lab_rad.outside_arrivals where order_id = o.id;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_returned', o.id::text, null, null, p->>'reason');
  elsif p_action = 'approve' then
$b$),
      (3, '^lab_rad\.outside_view$',
       $a$      'approved', (select jsonb_build_object('at', y.approved_at,$a$,
       $b$      'returned', (select jsonb_build_object('at', r.returned_at, 'by', lab_rad.who(r.returned_by), 'reason', r.reason) from lab_rad.outside_returns r where r.order_id = o.id and o.status = 'started' order by r.id desc limit 1),
      'approved', (select jsonb_build_object('at', y.approved_at,$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
