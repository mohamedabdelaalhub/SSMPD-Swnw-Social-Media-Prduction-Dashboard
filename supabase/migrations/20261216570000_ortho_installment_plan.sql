-- Orthodontic installment plan (owner 2026-12-16, relayed by main chat 9 and answered in the reception chat):
--   «زيارات المريض زي القسط بالظبط كل مرة يدفع وينقص من الفلوس اللي عليه» — revenue and the doctor's share per executed visit
--   (unchanged: the entitlement execute path), unpaid remainder stays on the patient (package AR invoice), the next payment settles
--   the oldest first (unchanged: collect walks the package invoices by created_at).
--   «اول زيارة بيتخصم منها في حساب الدكتور تكلفة التقويم» + answers «حساب الدكتور ... بيتحاسب بعد خصم المستلزم»,
--   «لو التكلفة كبيرة ... لغاية ما يخلص كامل التكلفة», «الجهاز بيتجاب من المعمل».
-- What this file adds (Finance 5 design: reuse the included-material slot of the existing fee formula, NO new GL leg — the lab bill
-- goes through the normal supplier path):
--   1. packages.lab_cost: optional «تكلفة التقويم (المعمل)» typed at sale (orthodontic_terms.lab_cost, 0..price).
--   2. clinic_reception.ortho_lab_takes(order_id, package_id, amount): on every executed visit of an ortho plan the doctor's fee base
--      loses least(lab cost not yet absorbed, that visit's base) — visit 1 first, the excess carries to the next visits until the
--      whole cost is absorbed. Remaining = lab_cost − takes of orders still 'completed' (a cancelled order frees its take).
--      Patched in ONE place of clinic_reception.service_operation 'execute' (exact anchor counted once, previous definition saved).
--   3. Deposit entered by reception: orthodontic_terms.deposit (0.01..price); the old fixed «price / 4» stays the default when
--      deposit is not sent (old clients unchanged). Patched in ONE place of the ortho sale check.
--   4. «التقويم خلص بدري» — public.clinic_reception_command 'ortho_finish_early' → clinic_reception.ortho_finish_early: the doctor who
--      confirms + a reason; the remaining planned visits are merged into the NEXT unused visit (its value = the sum), so executing that
--      visit through the normal execute path recognizes the remainder (revenue, doctor fee, lab take, 2151 use, AR for the unfunded
--      part). Price unchanged. Waiving any unpaid remainder = the existing four-eyes credit note. Logged in plan_amendments.
--      «المريض وقّف العلاج» = the existing package_cancel request (not touched).
--   5. Snapshot: ortho_lab_taken {package_id: amount} and ortho_finish_enabled.
-- Rollback: supabase/rollbacks/20261216570000_ortho_installment_plan.rollback.sql
begin;

do $$ declare d text; begin
  if to_regclass('clinic_reception.ortho_lab_takes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.amend_plan(uuid,jsonb,uuid)') is null then raise exception 'طبّق تعديلات خطة التقويم أولًا'; end if;
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  if (length(d)-length(replace(d,'is distinct from round(tp.price/4,2)','')))/length('is distinct from round(tp.price/4,2)') <> 1 then
    raise exception 'شرط مقدم التقويم في service_operation اتغيّر (md5 %)', md5(d); end if;
  if (length(d)-length(replace(d,'then included_cost else 0 end)*','')))/length('then included_cost else 0 end)*') <> 1
     or (length(d)-length(replace(d,'fee:=round(','')))/length('fee:=round(') <> 1 then
    raise exception 'سطر أتعاب الطبيب في service_operation اتغيّر (md5 %)', md5(d); end if;
  declare fl text := split_part(substring(d from position('fee:=round(' in d)), ';', 1); begin
    if (length(fl)-length(replace(fl,'platform_cut(','')))/length('platform_cut(') > 1
       or (length(fl)-length(replace(fl,'referral_cut','')))/length('referral_cut') > 1
       or (position('referral_cut' in fl) > 0 and substring(fl from 'clinic_reception\.referral_cut(?:_final)?\([^)]*\)') is null)
       or (position('platform_cut(' in fl) > 0 and position('clinic_reception.platform_cut(o.id,net)' in fl) = 0) then
      raise exception 'خصومات المنصة / الإحالة في سطر الأتعاب مش النسخة المتوقعة (md5 %)', md5(d); end if;
  end;
  if (length(d)-length(replace(d,$a$update clinic_reception.packages set payment_schedule=p_payload#>>'{orthodontic_terms,schedule}' where id=v;$a$,'')))
     / length($a$update clinic_reception.packages set payment_schedule=p_payload#>>'{orthodontic_terms,schedule}' where id=v;$a$) <> 1 then
    raise exception 'سطر حفظ جدول التقويم في service_operation اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.ortho_saved_defs(name text primary key, def text not null);
alter table clinic_reception.ortho_saved_defs enable row level security;
revoke all on clinic_reception.ortho_saved_defs from public, anon, authenticated;
insert into clinic_reception.ortho_saved_defs values
  ('service_operation', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure));

alter table clinic_reception.packages add column lab_cost numeric(14,2) not null default 0 check (lab_cost >= 0);

create table clinic_reception.ortho_lab_takes(
  order_id uuid primary key references clinic_reception.orders(id),
  package_id uuid not null references clinic_reception.packages(id),
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now());
create index ortho_lab_takes_package on clinic_reception.ortho_lab_takes(package_id);
alter table clinic_reception.ortho_lab_takes enable row level security;
revoke all on clinic_reception.ortho_lab_takes from public, anon, authenticated;

-- deposit typed by reception (default: the old quarter)
create function clinic_reception.ortho_deposit(p jsonb, price numeric) returns numeric
language sql immutable set search_path = pg_catalog, public as $$
  select case
    when coalesce(p#>>'{orthodontic_terms,deposit}','') = '' then round(price/4,2)
    when (p#>>'{orthodontic_terms,deposit}') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then null
    when (p#>>'{orthodontic_terms,deposit}')::numeric between 0.01 and price then (p#>>'{orthodontic_terms,deposit}')::numeric
  end $$;
revoke all on function clinic_reception.ortho_deposit(jsonb, numeric) from public, anon, authenticated;

create function clinic_reception.ortho_lab_cost(p jsonb, price numeric) returns numeric
language plpgsql immutable set search_path = pg_catalog, public as $$
declare s text := coalesce(p#>>'{orthodontic_terms,lab_cost}','');
begin
  if s = '' then return 0; end if;
  if s !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or s::numeric > price then
    raise exception 'تكلفة التقويم (المعمل) لازم تكون رقم من 0 لحد سعر الخطة'; end if;
  return s::numeric;
end $$;
revoke all on function clinic_reception.ortho_lab_cost(jsonb, numeric) from public, anon, authenticated;

-- lab cost of a plan already absorbed by other orders: each take scaled by the share of its service invoice still standing
-- (an approved service_void / credit_note gives its part back to the next visits — Finance 5)
create function clinic_reception.ortho_lab_used(p_package uuid, p_except uuid default null) returns numeric
language plpgsql stable set search_path = pg_catalog, public as $$
declare used_ numeric;
begin
  if to_regclass('clinic_reception.requests') is null then
    select coalesce(sum(t.amount),0) into used_ from clinic_reception.ortho_lab_takes t join clinic_reception.orders o on o.id = t.order_id
     where t.package_id = p_package and t.order_id is distinct from p_except and o.status = 'completed';
    return used_;
  end if;
  execute $q$
    -- no service invoice (or a zero one) → nothing credited → the whole take counts (NULL must not scale it to 0)
    select coalesce(sum(round(t.amount * greatest(0, coalesce(1 - coalesce(c.credited,0) / nullif(i.amount,0), 1)), 2)),0)
      from clinic_reception.ortho_lab_takes t
      join clinic_reception.orders o on o.id = t.order_id and o.status = 'completed'
      left join clinic_reception.invoices i on i.order_id = o.id and i.kind = 'service'
      left join lateral (select sum(q.amount) credited from clinic_reception.requests q
                          where q.subject_id = i.id and q.kind in ('credit_note','service_void') and q.status = 'approved') c on true
     where t.package_id = $1 and t.order_id is distinct from $2 $q$ into used_ using p_package, p_except;
  return coalesce(used_, 0);
end $$;
revoke all on function clinic_reception.ortho_lab_used(uuid, uuid) from public, anon, authenticated;

-- the part of the plan's lab cost taken off THIS order's fee base (visit 1 first, carried until absorbed)
create function clinic_reception.ortho_lab_take(p_order uuid, p_base numeric) returns numeric
language plpgsql set search_path = pg_catalog, public as $$
declare pkg clinic_reception.packages%rowtype; left_ numeric; take numeric;
begin
  select b.* into pkg from clinic_reception.orders o
    join clinic_reception.entitlements e on e.id = o.entitlement_id
    join clinic_reception.packages b on b.id = e.package_id
   where o.id = p_order and b.payment_schedule is not null and b.lab_cost > 0
   for update of b;   -- two visits finished at once cannot both take the same remainder
  if not found then return 0; end if;
  left_ := pkg.lab_cost - clinic_reception.ortho_lab_used(pkg.id, p_order);
  take := round(greatest(0, least(left_, coalesce(p_base,0))), 2);
  delete from clinic_reception.ortho_lab_takes where order_id = p_order;
  if take > 0 then
    insert into clinic_reception.ortho_lab_takes(order_id, package_id, amount) values (p_order, pkg.id, take);
  end if;
  return take;
end $$;
revoke all on function clinic_reception.ortho_lab_take(uuid, numeric) from public, anon, authenticated;

do $$ declare d text; begin
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  d := replace(d, 'is distinct from round(tp.price/4,2)', 'is distinct from clinic_reception.ortho_deposit(p_payload,tp.price)');
  d := replace(d, $a$update clinic_reception.packages set payment_schedule=p_payload#>>'{orthodontic_terms,schedule}' where id=v;$a$,
    $b$update clinic_reception.packages set payment_schedule=p_payload#>>'{orthodontic_terms,schedule}',lab_cost=clinic_reception.ortho_lab_cost(p_payload,tp.price) where id=v;$b$);
  d := replace(d, 'then included_cost else 0 end)*',
    'then included_cost else 0 end-clinic_reception.ortho_lab_take(o.id,net'
    || case when position('clinic_reception.platform_cut(o.id,net)' in split_part(substring(d from position('fee:=round(' in d)), ';', 1)) > 0
            then '-clinic_reception.platform_cut(o.id,net)' else '' end
    -- the SAME referral call as the fee line (live: referral_cut_final(o.id,net,included_cost), idempotent) — never a different one,
    -- so the take base can't read a commission the fee line has not stored yet (Finance 5)
    || coalesce('-' || substring(split_part(substring(d from position('fee:=round(' in d)), ';', 1) from 'clinic_reception\.referral_cut(?:_final)?\([^)]*\)'), '')
    || '-case when agreement.deduct_material_cost then included_cost else 0 end))*');
  execute d;
end $$;

-- doctor waiver (#1459–#1461): the waiver share base loses the same lab take (line_relief_supplies slot — Finance 5)
do $$ begin
  if to_regprocedure('clinic_reception.line_relief_supplies(uuid)') is not null then
    alter function clinic_reception.line_relief_supplies(uuid) rename to line_relief_supplies_before_ortho;
    create function clinic_reception.line_relief_supplies(p_order uuid) returns numeric
    language sql stable security definer set search_path = pg_catalog, public as $f$
      select clinic_reception.line_relief_supplies_before_ortho(p_order)
           + coalesce((select t.amount from clinic_reception.ortho_lab_takes t where t.order_id = p_order), 0) $f$;
    revoke all on function clinic_reception.line_relief_supplies(uuid) from public, anon, authenticated;
  end if;
end $$;

-- package waiver (#1461): the patient's share on an ortho plan visit is computed on the base AFTER the lab take
do $$ begin
  if to_regprocedure('clinic_reception.package_waiver_share(uuid)') is not null then
    alter function clinic_reception.package_waiver_share(uuid) rename to package_waiver_share_before_ortho;
    create function clinic_reception.package_waiver_share(p_order uuid) returns jsonb
    language plpgsql stable security definer set search_path = pg_catalog, public as $f$
    declare sh jsonb := clinic_reception.package_waiver_share_before_ortho(p_order); take numeric; v numeric; share_ numeric;
    begin
      if sh is null then return null; end if;
      select t.amount into take from clinic_reception.ortho_lab_takes t where t.order_id = p_order;
      if coalesce(take, 0) <= 0 then return sh; end if;
      v := (sh->>'value')::numeric;
      -- evaluated after execution: the referral commission is already stored, so referral_cut() reads the final value
      share_ := least(v, round(greatest(0, v - clinic_reception.platform_cut(p_order, v) - clinic_reception.referral_cut(p_order)
                      - coalesce((sh->>'supplies')::numeric, 0) - take) * (sh->>'rate')::numeric / 100, 2));
      if share_ <= 0 then return null; end if;
      return sh || jsonb_build_object('share', share_, 'ortho_lab_take', take);
    end $f$;
    revoke all on function clinic_reception.package_waiver_share(uuid) from public, anon, authenticated;
  end if;
end $$;

-- «التقويم خلص بدري»: merge every remaining planned visit into the next unused one
create function clinic_reception.ortho_finish_early(w uuid, p jsonb, t uuid) returns jsonb
language plpgsql set search_path = pg_catalog, public as $$
declare
  actor uuid := clinic_reception.access(w, 'manage');
  pkg clinic_reception.packages%rowtype;
  previous clinic_reception.plan_amendments%rowtype;
  target clinic_reception.entitlements%rowtype;
  merged numeric; merged_inst numeric; old_terms jsonb; doc clinic_reception.providers%rowtype;
begin
  if t is null or jsonb_typeof(p) is distinct from 'object' or octet_length(p::text) > 4000
     or length(trim(coalesce(p->>'reason',''))) not between 5 and 500 then
    raise exception 'اكتب سبب إنهاء التقويم بدري (5 حروف على الأقل)'; end if;
  perform 1 from clinic_reception.workspaces where id = w for update;
  select * into previous from clinic_reception.plan_amendments where workspace_id = w and actor_id = actor and token = t;
  if found then
    if previous.request is distinct from p then raise exception 'مفتاح الإعادة مرتبط بتعديل آخر'; end if;
    return jsonb_build_object('id', previous.package_id);
  end if;
  select * into pkg from clinic_reception.packages
   where id = (p->>'package_id')::uuid and workspace_id = w and status = 'active' and payment_schedule is not null for update;
  if not found then raise exception 'اختر خطة تقويم نشطة'; end if;
  select * into doc from clinic_reception.providers where id = (p->>'provider_id')::uuid and workspace_id = w and active and doctor_key is not null;
  if not found then raise exception 'اختار الدكتور اللي أكّد إن التقويم خلص (دكتور، مش وحدة)'; end if;
  select * into target from clinic_reception.entitlements
   where package_id = pkg.id and used = 0 and recognized = 0 order by visit_no limit 1 for update;
  if not found then raise exception 'مفيش زيارات متبقية في الخطة'; end if;
  if not exists (select 1 from clinic_reception.entitlements where package_id = pkg.id and visit_no > target.visit_no) then
    raise exception 'دي آخر زيارة في الخطة أصلًا — نفّذها عادي'; end if;
  if exists (select 1 from clinic_reception.entitlements where package_id = pkg.id and visit_no > target.visit_no and (used > 0 or recognized > 0))
     or exists (select 1 from clinic_reception.appointments where package_id = pkg.id and package_visit_no > target.visit_no
                and status in ('booked','arrived','completed'))
     or exists (select 1 from clinic_reception.orders o join clinic_reception.entitlements e on e.id = o.entitlement_id
                where e.package_id = pkg.id and e.visit_no > target.visit_no and o.status <> 'cancelled') then
    raise exception 'فيه زيارة بعد زيارة % محجوزة أو متنفذة — راجعها الأول', target.visit_no; end if;
  select jsonb_build_object('price', pkg.contract_price, 'visits', pkg.visits, 'kind', 'ortho_finish_early',
    'doctor', doc.id, 'target_visit', target.visit_no,
    'lines', (select jsonb_agg(to_jsonb(e) order by e.visit_no) from clinic_reception.entitlements e where package_id = pkg.id and visit_no >= target.visit_no),
    'installments', (select jsonb_agg(to_jsonb(i) order by i.plan_visit_no) from clinic_reception.installments i where package_id = pkg.id))
    into old_terms;
  select sum(allocated_value) into merged from clinic_reception.entitlements where package_id = pkg.id and visit_no >= target.visit_no;
  update clinic_reception.entitlements set allocated_value = merged where id = target.id;
  delete from clinic_reception.entitlements where package_id = pkg.id and visit_no > target.visit_no;
  select coalesce(sum(amount),0) into merged_inst from clinic_reception.installments
   where package_id = pkg.id and plan_visit_no >= target.visit_no and invoice_id is null;
  delete from clinic_reception.installments where package_id = pkg.id and plan_visit_no > target.visit_no and invoice_id is null;
  update clinic_reception.installments set amount = merged_inst
   where package_id = pkg.id and plan_visit_no = target.visit_no and invoice_id is null;
  update clinic_reception.packages set visits = target.visit_no where id = pkg.id;
  insert into clinic_reception.plan_amendments(workspace_id, actor_id, token, package_id, request, previous_terms)
  values (w, actor, t, pkg.id, p, old_terms);
  return jsonb_build_object('id', pkg.id, 'final_visit', target.visit_no, 'final_value', merged);
end $$;
revoke all on function clinic_reception.ortho_finish_early(uuid, jsonb, uuid) from public, anon, authenticated;

alter function public.clinic_reception_command(uuid,text,jsonb,uuid) rename to command_before_ortho_finish;
alter function public.command_before_ortho_finish(uuid,text,jsonb,uuid) set schema clinic_reception;
revoke all on function clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid) from public, anon, authenticated;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_action = 'ortho_finish_early' then return clinic_reception.ortho_finish_early(p_workspace, p_payload, p_token); end if;
  return clinic_reception.command_before_ortho_finish(p_workspace, p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;

alter function public.clinic_reception_snapshot(uuid,date,date) rename to snapshot_before_ortho_plan;
alter function public.snapshot_before_ortho_plan(uuid,date,date) set schema clinic_reception;
revoke all on function clinic_reception.snapshot_before_ortho_plan(uuid,date,date) from public, anon, authenticated;
create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.snapshot_before_ortho_plan(p_workspace, p_from, p_to); scope text := 'all';
begin
  if to_regprocedure('public.money_scope()') is not null then execute 'select public.money_scope()' into scope; end if;
  if scope = 'none' then   -- lab cost is a money field: hidden like the other money fields
    return r || jsonb_build_object('ortho_finish_enabled', true, 'ortho_lab_taken', '{}'::jsonb,
      'packages', (select coalesce(jsonb_agg(x - 'lab_cost'), '[]'::jsonb) from jsonb_array_elements(coalesce(r->'packages', '[]'::jsonb)) x));
  end if;
  return r || jsonb_build_object(
    'ortho_finish_enabled', true,
    'ortho_lab_taken', (select coalesce(jsonb_object_agg(b.id, clinic_reception.ortho_lab_used(b.id)), '{}'::jsonb)
       from clinic_reception.packages b where b.workspace_id = p_workspace and b.lab_cost > 0));
end $$;
revoke all on function public.clinic_reception_snapshot(uuid,date,date) from public, anon, authenticated;
grant execute on function public.clinic_reception_snapshot(uuid,date,date) to authenticated;
commit;
