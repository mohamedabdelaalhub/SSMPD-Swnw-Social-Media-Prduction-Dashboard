-- LIVE dry-run of 20261219210000_shift_auto_review_actor (rolled back entirely; nothing stays). Run as the DB owner through the ops bridge.
-- Proves: a never-collected collection shift (opened at 0, no lines, nothing pending) cannot be closed at 0 BEFORE the body (audit actor NULL)
-- and closes by itself AFTER it (status reviewed, reviewed_by still NULL, the audit row's actor = the cashier who closed), through BOTH screen
-- paths — public.clinic_finance_end_empty («أقفل الوردية») and public.clinic_finance_treasury_command('end_shift', counts all 0) («إنهاء ورديتي») —
-- as that cashier (JWT claims + role authenticated). Every attempt is a probe undone by its own sub-transaction; the exact rollback restores
-- the old body. Fixture: an existing OPEN zero shift if there is one,
-- else a fresh 0 shift on a free collection drawer — both made/used under the FM's claims (live audit triggers need an actor).
do $g$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is null or to_regclass('clinic_finance.shift_auto_review_zero_saved') is null then
    raise exception 'طبّق 20261218150000 الأول'; end if;
  if to_regclass('clinic_finance.auto_review_actor_saved') is not null then raise exception 'الملف ده متطبّق بالفعل'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5 on commit drop as select 'auto_review'::text k, md5(pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure)) v
  union all select 'auto_review_acl', (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure);
create temp table _fx(shift_id uuid, cashier uuid, cashier_uid uuid, made boolean, b_empty text, b_end text, a_empty text, a_end text) on commit drop;

-- the close as the cashier does it through one screen path ('end_empty' = «أقفل الوردية», 'end_shift' = «إنهاء ورديتي» with a count of 0);
-- a PROBE: the result (status · reviewed_by · audit actor) is read and the whole attempt is undone by its own sub-transaction either way.
create function pg_temp.close_as(p_shift uuid, p_uid uuid, p_path text) returns text language plpgsql as $f$
declare err text; st text; rby uuid; act uuid;
begin
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p_uid::text, true);
    execute 'set local role authenticated';
    if p_path = 'end_empty' then
      if to_regprocedure('public.clinic_finance_end_empty(uuid,text)') is null then execute 'reset role'; raise exception 'NOPATH'; end if;
      perform public.clinic_finance_end_empty(p_shift, 'اختبار إقفال وردية بدون تحصيل');
    else
      perform public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', p_shift, 'note', 'اختبار إقفال وردية بدون تحصيل',
        'counts', jsonb_build_object('200', 0, '100', 0, '50', 0, '20', 0, '10', 0, '5', 0, '1', 0, '0.5', 0, '0.25', 0)), gen_random_uuid());
    end if;
    execute 'reset role';
    select s.status, s.reviewed_by into st, rby from clinic_finance.shifts s where s.id = p_shift;
    select x.actor into act from clinic_finance.audit x where x.entity_id = p_shift and x.action = 'shift_reviewed' order by x.id desc limit 1;
    raise exception 'PROBE|%|%|%', st, coalesce(rby::text, 'null'), coalesce(act::text, 'none');
  exception when others then
    get stacked diagnostics err = message_text;
    execute 'reset role';
  end;
  return case when err like 'PROBE|%' then err else 'ERR|' || err end;
end $f$;

do $t$
declare fm_uid uuid; fm_id uuid; sid uuid; who uuid; wuid uuid; reg uuid; made boolean := false; pc boolean;
begin
  select ad.user_id, ad.id into fm_uid, fm_id from public.admins ad where ad.active and ad.user_id is not null
     and ad.role in ('financial_manager', 'super_admin') order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm_uid::text, true);
  -- an existing open never-collected zero shift (no lines, nothing pending, not main / intermediate / platform custody)
  for sid, who in select s.id, s.cashier_id from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
       where s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false) and r.treasury_kind = 'collection'
         and coalesce(s.opening_book, 0) = 0 and s.cashier_id <> fm_id
         and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = r.id)
         and not exists (select 1 from clinic_finance.entries e where e.shift_id = s.id)
         and not exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = s.id or h.to_shift = s.id)
         and not exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id)
       order by s.opened_at limit 10 loop
    pc := false;
    if to_regclass('clinic_finance.platform_custody') is not null then
      execute 'select exists (select 1 from clinic_finance.platform_custody p join clinic_finance.shifts s on s.register_id = p.register_id where s.id = $1)' into pc using sid;
    end if;
    exit when not pc;
    sid := null;
  end loop;
  if sid is null then
    -- a fresh 0 shift on a free configured collection drawer, for an active staff member with no open shift
    for reg in select r.id from clinic_finance.registers r
                where r.treasury_kind = 'collection' and r.account_code is not null
                  and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = r.id)
                  and not exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed')
                order by r.id loop
      if to_regclass('clinic_finance.platform_custody') is not null then
        execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into pc using reg;
        if pc then continue; end if;
      end if;
      select a.id into who from public.admins a
       where a.active and a.user_id is not null and a.id <> fm_id
         and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
         and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = a.id and s.status <> 'reviewed')
       order by (a.id = (select assigned_to from clinic_finance.registers where id = reg)) desc, (a.role = 'reception') desc, a.id limit 1;
      exit when who is null;
      begin
        if (select assigned_to from clinic_finance.registers where id = reg) is distinct from who then
          update clinic_finance.registers set assigned_to = who where id = reg;   -- assigned_to only; account_code untouched
        end if;
        insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (reg, who, gen_random_uuid(), 0) returning id into sid;
        made := true; exit;
      exception when others then sid := null;
      end;
    end loop;
  end if;
  select a.user_id into wuid from public.admins a where a.id = who;
  insert into _fx values (sid, who, wuid, made, null, null, null, null);
end $t$;
update _fx set b_empty = pg_temp.close_as(shift_id, cashier_uid, 'end_empty'), b_end = pg_temp.close_as(shift_id, cashier_uid, 'end_shift') where shift_id is not null;
insert into _r(step, ok, detail) select '00 fixture', shift_id is not null and cashier_uid is not null,
  coalesce('shift ' || shift_id || case when made then ' (made here)' else ' (existing open zero shift)' end, 'no open zero shift and no free collection drawer') from _fx;
insert into _r(step, ok, detail) select '01a before: «أقفل الوردية» (end_empty) fails on the audit actor', b_empty ~ 'actor' or b_empty = 'ERR|NOPATH', b_empty from _fx where shift_id is not null;
insert into _r(step, ok, detail) select '01b before: «إنهاء ورديتي» at 0 (end_shift) fails on the audit actor', b_end ~ 'actor', b_end from _fx where shift_id is not null;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is null or to_regclass('clinic_finance.shift_auto_review_zero_saved') is null then
    raise exception 'طبّق 20261218150000 الأول'; end if;
  if to_regclass('clinic_finance.auto_review_actor_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.auto_review_actor_saved(name text primary key, def text not null);
alter table clinic_finance.auto_review_actor_saved enable row level security;
revoke all on clinic_finance.auto_review_actor_saved from public, anon, authenticated;

do $$
declare d text; n int;
  a constant text := $a$values (p_actor, 'shift_reviewed', s.id,$a$;
  b constant text := $b$values (coalesce(p_actor, public.my_admin_id(), s.cashier_id), 'shift_reviewed', s.id,$b$;
begin
  d := pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في shift_auto_review اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  insert into clinic_finance.auto_review_actor_saved values ('shift_auto_review', d);
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;
-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

update _fx set a_empty = pg_temp.close_as(shift_id, cashier_uid, 'end_empty'), a_end = pg_temp.close_as(shift_id, cashier_uid, 'end_shift') where shift_id is not null;
insert into _r(step, ok, detail) select '02 after: «أقفل الوردية» (end_empty) closes it by itself — reviewed, reviewed_by empty, audit actor = the cashier',
  case when b_empty = 'ERR|NOPATH' then a_empty = 'ERR|NOPATH' else a_empty = 'PROBE|reviewed|null|' || cashier end,
  case when a_empty = 'ERR|NOPATH' then 'SKIPPED: end_empty not on this server' else a_empty end from _fx where shift_id is not null;
insert into _r(step, ok, detail) select '03 after: «إنهاء ورديتي» at 0 (end_shift) closes it by itself — reviewed, reviewed_by empty, audit actor = the cashier',
  a_end = 'PROBE|reviewed|null|' || cashier, a_end from _fx where shift_id is not null;
insert into _r(step, ok, detail) select '04 the probes left the shift as it was', s.status = 'open' and s.ended_at is null, s.status from _fx f join clinic_finance.shifts s on s.id = f.shift_id;
insert into _r(step, ok, detail) select '05 old body saved', exists (select 1 from clinic_finance.auto_review_actor_saved), 'saved';

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.auto_review_actor_saved') is null then raise exception 'الملف 20261219210000 مش متطبّق'; end if;
  select def into d from clinic_finance.auto_review_actor_saved where name = 'shift_auto_review';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;
drop table clinic_finance.auto_review_actor_saved;
-- <<< rollback <<<

insert into _r(step, ok, detail) select '06 rollback: body + ACL exact', bool_and(m.v = n.v), string_agg(m.k || case when m.v = n.v then ' same' else ' DIFFERS' end, ' · ')
  from _md5 m join (select 'auto_review'::text k, md5(pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure)) v
                     union all select 'auto_review_acl', (select coalesce(array_to_string(array(select x::text from unnest(proacl) x order by 1), ' '), 'default') from pg_proc where oid = 'clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure)) n on n.k = m.k;
insert into _r(step, ok, detail) select '07 rollback: saved table gone', to_regclass('clinic_finance.auto_review_actor_saved') is null, 'gone';
select step, ok, detail from _r order by n;
rollback;
