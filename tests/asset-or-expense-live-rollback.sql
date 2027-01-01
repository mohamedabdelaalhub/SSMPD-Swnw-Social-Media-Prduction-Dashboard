-- Live dry run of 20261217010000_asset_or_expense («مصروف أو أصل ثابت» + «معدلات الإهلاك»). Ends in ROLLBACK: nothing is kept.
-- Throwaway logins (created here, rolled back): a super admin (maker), a general manager (checker), a reception login.
-- Failures first (refusals), then: a received store line → asset (rate edited), on credit from a supplier → asset (1.00),
-- bank → expense (1.00); postings, stock, supplier balance, asset register. Expected: every row of ae_result PASS.
begin;
create temp table ae_result(n serial, step text, ok boolean, note text);
grant all on ae_result to authenticated;
grant usage, select on sequence ae_result_n_seq to authenticated;
-- >>> body >>>
do $$
begin
  if to_regclass('clinic_finance.asset_types') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.business_requests') is null or to_regclass('clinic_finance.supplier_receipts') is null
     or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null or to_regprocedure('clinic_finance.post_inventory_usage()') is null then
    raise exception 'مكونات الأصول والمخزن مش موجودة'; end if;
  if (select count(*) from clinic_finance.accounts where code in ('1211', '1131', '2111', '1111', '1112')) <> 5 then raise exception 'حسابات الأصول ناقصة'; end if;
end $$;

create table clinic_finance.asset_choice_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.asset_choice_saved_defs enable row level security;
revoke all on clinic_finance.asset_choice_saved_defs from public, anon, authenticated;
insert into clinic_finance.asset_choice_saved_defs values ('clinic_finance.post_inventory_usage()', pg_get_functiondef('clinic_finance.post_inventory_usage()'::regprocedure));

-- 1. depreciation per asset type (data)
create table clinic_finance.asset_types(
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (length(btrim(name)) between 2 and 120),
  life_years numeric(5,2) not null check (life_years > 0 and life_years <= 100),
  active boolean not null default true,
  sort int not null default 0,
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
alter table clinic_finance.asset_types enable row level security;
revoke all on clinic_finance.asset_types from public, anon, authenticated;
insert into clinic_finance.asset_types(name, life_years, sort) values
  ('رنين مغناطيسي MRI', 5, 1), ('أشعة مقطعية CT', 5, 2), ('سونار / دوبلر', 5, 3), ('أشعة X / C-Arm', 5, 4), ('رسم مخ / رسم عضلات', 5, 5),
  ('رسم قلب ECG', 5, 6), ('عزل غرفة الرنين', 10, 7), ('جهاز تنفس صناعي', 7, 8), ('مونيتور مريض', 5, 9), ('صادم كهربائي', 5, 10),
  ('جهاز تخدير', 7, 11), ('مضخات محاليل / سرنجات', 5, 12), ('ترابيزة عمليات', 15, 13), ('كشافات عمليات', 10, 14), ('جهاز كي كهربائي', 7, 15),
  ('مناظير', 5, 16), ('أجهزة تحاليل (كيمياء / دم)', 5, 17), ('ميكروسكوب / طرد مركزي', 7, 18), ('كابينة أمان بيولوجي', 15, 19), ('أوتوكلاف', 10, 20),
  ('سرير كشف', 15, 21), ('جهاز ضغط إلكتروني', 6, 22), ('أدوات جراحية يدوية', 3, 23), ('مواسير الغازات الطبية', 15, 24),
  ('أثاث (مكاتب، كراسي، دواليب)', 10, 25), ('كمبيوتر / تابلت / موبايل', 3, 26), ('كاميرات وشاشات', 5, 27), ('تكييفات', 10, 28),
  ('ليزر (كانديلا)', 5, 29), ('أشعة أسنان', 5, 30), ('كرسي / يونت أسنان وأجهزة علاج طبيعي', 7, 31);

-- 2. the choice, waiting for approval
create table clinic_finance.asset_classifications(
  id uuid primary key default gen_random_uuid(),
  choice text not null check (choice in ('asset', 'expense')),
  funding text not null check (funding in ('store', 'supplier', 'cash', 'bank')),
  movement_id uuid references public.inventory_movements(id),
  quantity numeric(14,3),
  supplier_id uuid references public.inventory_suppliers(id),
  supplier_ref text,
  shift_id uuid references clinic_finance.shifts(id),
  name text not null check (length(btrim(name)) between 2 and 160),
  cost numeric(14,2) not null check (cost > 0),
  asset_type_id uuid references clinic_finance.asset_types(id),
  default_years numeric(5,2),
  life_years numeric(5,2),
  edit_reason text,
  residual numeric(14,2) not null default 0,
  start_date date,
  expense_account text references clinic_finance.accounts(code),
  note text not null default '',
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_by uuid not null references public.admins(id),
  token uuid not null,
  created_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  asset_request_id uuid references clinic_finance.business_requests(id),
  unique (created_by, token),
  check ((funding = 'store') = (movement_id is not null)),
  check (funding <> 'supplier' or supplier_id is not null),
  check (choice <> 'asset' or (asset_type_id is not null and life_years > 0 and start_date is not null and residual >= 0 and residual < cost)),
  check (choice <> 'expense' or expense_account is not null));
create index asset_classifications_movement on clinic_finance.asset_classifications(movement_id);
alter table clinic_finance.asset_classifications enable row level security;
revoke all on clinic_finance.asset_classifications from public, anon, authenticated;

-- 3. the store issue of a classified line must not also post a consumption expense
do $$
declare d text; n int;
  a text := $a$coalesce(new.reference_type,'')<>'supplier_return'$a$;
  b text := $b$coalesce(new.reference_type,'') not in ('supplier_return','asset_classification')$b$;
begin
  d := pg_get_functiondef('clinic_finance.post_inventory_usage()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'post_inventory_usage anchor found % times (expected 1, md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.post_inventory_usage() from public, anon, authenticated;

-- what is still free on a received line (received − supplier returns − classifications, pending or approved)
create function clinic_finance.asset_line_free(p_movement uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select m.quantity_delta
         - coalesce((select sum(a.quantity) from clinic_finance.supplier_actions a where a.movement_id = m.id and a.kind = 'supplier_return' and a.status in ('pending', 'approved')), 0)
         - coalesce((select sum(c.quantity) from clinic_finance.asset_classifications c where c.movement_id = m.id and c.status in ('pending', 'approved')), 0)
    from public.inventory_movements m where m.id = p_movement and m.movement_type = 'receipt' and m.reference_type = 'purchase'
$$;
revoke all on function clinic_finance.asset_line_free(uuid) from public, anon, authenticated;

create function clinic_finance.asset_choice_row(c clinic_finance.asset_classifications) returns jsonb language sql stable security definer
set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', c.id, 'choice', c.choice, 'funding', c.funding, 'name', c.name, 'cost', c.cost, 'quantity', c.quantity,
    'status', c.status, 'note', c.note, 'created_at', c.created_at, 'reviewed_at', c.reviewed_at, 'review_note', c.review_note,
    'by', (select name from public.admins where id = c.created_by), 'reviewer', (select name from public.admins where id = c.reviewed_by),
    'created_by', c.created_by,
    'supplier', (select name from public.inventory_suppliers where id = c.supplier_id), 'supplier_ref', c.supplier_ref,
    'item', (select i.name from public.inventory_movements m join public.inventory_items i on i.id = m.item_id where m.id = c.movement_id),
    'invoice', (select r.reference from public.inventory_movements m join clinic_finance.supplier_receipts r on m.reference_id = r.order_id and m.created_at = r.created_at where m.id = c.movement_id),
    'type', (select name from clinic_finance.asset_types where id = c.asset_type_id), 'default_years', c.default_years, 'life_years', c.life_years,
    'default_rate', case when c.default_years > 0 then round(100 / c.default_years, 2) end, 'rate', case when c.life_years > 0 then round(100 / c.life_years, 2) end,
    'edited', c.choice = 'asset' and c.life_years is distinct from c.default_years, 'edit_reason', c.edit_reason,
    'residual', c.residual, 'start_date', c.start_date,
    'monthly', case when c.choice = 'asset' then round((c.cost - c.residual) / greatest(round(c.life_years * 12), 1), 2) end,
    'months', case when c.choice = 'asset' then round(c.life_years * 12)::int end,
    'expense_account', c.expense_account, 'expense_name', (select name from clinic_finance.accounts where code = c.expense_account),
    'debit', case when c.choice = 'asset' then '1211' else c.expense_account end,
    'credit', case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end,
    'asset_ref', (select reference from clinic_finance.business_requests where id = c.asset_request_id))
$$;
revoke all on function clinic_finance.asset_choice_row(clinic_finance.asset_classifications) from public, anon, authenticated;

-- 4. the RPC
create function public.clinic_finance_asset_choice(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; c clinic_finance.asset_classifications%rowtype; mv public.inventory_movements%rowtype; ty clinic_finance.asset_types%rowtype;
  tok uuid; q numeric; cost numeric; yrs numeric; ok boolean; rnote text; ar uuid; months int; deb text; cre text; nm text;
begin
  p := coalesce(p, '{}');
  if p_action = 'context' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'),
      'types', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'life_years', t.life_years, 'rate', round(100 / t.life_years, 2), 'active', t.active)
                  order by t.sort, t.name), '[]') from clinic_finance.asset_types t where t.active or coalesce((p->>'all')::boolean, false)),
      'expense_accounts', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name) order by a.code), '[]') from clinic_finance.accounts a where a.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like a.code || '%' and b.code <> a.code)),
      'suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name), '[]') from public.inventory_suppliers s where s.active),
      'line', (select jsonb_build_object('movement_id', m.id, 'item', i.name, 'unit', i.base_unit, 'unit_cost', m.unit_cost, 'received', m.quantity_delta,
                 'free', clinic_finance.asset_line_free(m.id), 'invoice', r.reference, 'supplier', s.name)
                 from public.inventory_movements m join public.inventory_items i on i.id = m.item_id
                 left join clinic_finance.supplier_receipts r on m.reference_id = r.order_id and m.created_at = r.created_at
                 left join public.inventory_suppliers s on s.id = r.supplier_id
                where m.id = nullif(p->>'movement_id', '')::uuid),
      'lines_done', (select coalesce(jsonb_agg(jsonb_build_object('movement_id', x.movement_id, 'status', x.status, 'choice', x.choice)), '[]')
                       from clinic_finance.asset_classifications x where x.movement_id = any (select (e)::uuid from jsonb_array_elements_text(coalesce(p->'movement_ids', '[]')) e)));

  elsif p_action = 'request' then
    me := clinic_finance.require_access('create');
    tok := nullif(p->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    perform pg_advisory_xact_lock(hashtextextended('asset-choice:' || me || ':' || tok, 0));
    select * into c from clinic_finance.asset_classifications where created_by = me and token = tok;
    if found then return clinic_finance.asset_choice_row(c) || jsonb_build_object('repeat', true); end if;
    c := null; c.id := gen_random_uuid(); c.created_by := me; c.token := tok; c.status := 'pending'; c.created_at := now(); c.residual := 0;
    c.choice := p->>'choice'; c.funding := p->>'funding';
    if c.choice is null or c.choice not in ('asset', 'expense') then raise exception 'اختار مصروف أو أصل ثابت'; end if;
    if c.funding is null or c.funding not in ('store', 'supplier', 'cash', 'bank') then raise exception 'اختار اتدفع منين'; end if;
    c.note := btrim(coalesce(p->>'note', ''));
    if c.funding = 'store' then
      select * into mv from public.inventory_movements where id = nullif(p->>'movement_id', '')::uuid and movement_type = 'receipt' and reference_type = 'purchase';
      if not found then raise exception 'اختار صنف من فاتورة مورد'; end if;
      perform pg_advisory_xact_lock(hashtextextended('asset-line:' || mv.id, 0));
      q := nullif(p->>'quantity', '')::numeric;
      if q is null or q <= 0 or q::text in ('NaN', 'Infinity', '-Infinity') or q <> round(q, 3) then raise exception 'راجع الكمية'; end if;
      if q > clinic_finance.asset_line_free(mv.id) then raise exception 'الكمية أكبر من المتاح من الصنف ده (%)', clinic_finance.asset_line_free(mv.id); end if;
      c.movement_id := mv.id; c.quantity := q; c.cost := round(q * mv.unit_cost, 2);
      if c.cost <= 0 then raise exception 'الصنف ده من غير تكلفة'; end if;
      c.name := coalesce(nullif(btrim(p->>'name'), ''), (select name from public.inventory_items where id = mv.item_id));
    else
      c.cost := nullif(p->>'cost', '')::numeric;
      if c.cost is null or c.cost <= 0 or c.cost::text in ('NaN', 'Infinity', '-Infinity') or c.cost <> round(c.cost, 2) then raise exception 'اكتب التمن'; end if;
      c.name := btrim(coalesce(p->>'name', ''));
      if c.funding = 'supplier' then
        select id into c.supplier_id from public.inventory_suppliers where id = nullif(p->>'supplier_id', '')::uuid and active;
        if c.supplier_id is null then raise exception 'اختار المورد'; end if;
        c.supplier_ref := btrim(coalesce(p->>'supplier_ref', ''));
        if length(c.supplier_ref) < 2 then raise exception 'اكتب رقم فاتورة المورد'; end if;
      elsif c.funding = 'cash' then
        c.shift_id := nullif(p->>'shift_id', '')::uuid;
        if c.shift_id is null then raise exception 'اختار الوردية النقدية'; end if;
      end if;
    end if;
    if length(coalesce(c.name, '')) < 2 then raise exception 'اكتب اسم الجهاز أو الأصل'; end if;
    if c.choice = 'asset' then
      select * into ty from clinic_finance.asset_types where id = nullif(p->>'asset_type_id', '')::uuid and active;
      if not found then raise exception 'اختار نوع الأصل'; end if;
      c.asset_type_id := ty.id; c.default_years := ty.life_years;
      yrs := coalesce(nullif(p->>'life_years', '')::numeric, ty.life_years);
      if yrs <= 0 or yrs > 100 or round(yrs * 12) < 1 then raise exception 'راجع العمر بالسنين'; end if;
      c.life_years := yrs;
      if yrs <> ty.life_years then
        c.edit_reason := btrim(coalesce(p->>'edit_reason', ''));
        if length(c.edit_reason) < 3 then raise exception 'اكتب سبب تعديل المعدل'; end if;
      end if;
      c.residual := coalesce(nullif(p->>'residual', '')::numeric, 0);
      if c.residual < 0 or c.residual >= c.cost then raise exception 'قيمته في الآخر لازم تكون أقل من التمن'; end if;
      c.start_date := nullif(p->>'start_date', '')::date;
      if c.start_date is null then raise exception 'اكتب بدأ يشتغل من'; end if;
    else
      select a.code into c.expense_account from clinic_finance.accounts a where a.code = p->>'expense_account' and a.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like a.code || '%' and b.code <> a.code);
      if c.expense_account is null then raise exception 'اختار حساب المصروف'; end if;
    end if;
    insert into clinic_finance.asset_classifications select c.*;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'asset_choice_request', c.id, jsonb_build_object('choice', c.choice, 'funding', c.funding, 'cost', c.cost));
    return clinic_finance.asset_choice_row(c);

  elsif p_action = 'pending' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('can_review', clinic_finance.allowed('review'), 'me', me,
      'items', (select coalesce(jsonb_agg(clinic_finance.asset_choice_row(x) || jsonb_build_object('mine', x.created_by = me)
                  order by x.status <> 'pending', x.created_at desc), '[]')
                  from clinic_finance.asset_classifications x where x.status = 'pending' or x.reviewed_at > now() - interval '30 days'));

  elsif p_action = 'review' then
    me := clinic_finance.require_access('review');
    select * into c from clinic_finance.asset_classifications where id = nullif(p->>'id', '')::uuid for update;
    if not found or c.status <> 'pending' then raise exception 'الطلب مش متاح للاعتماد'; end if;
    if c.created_by = me then raise exception 'مينفعش تعتمد طلبك بنفسك — لازم حد تاني' using errcode = '42501'; end if;
    ok := (p->>'approve')::boolean; rnote := btrim(coalesce(p->>'note', ''));
    if ok is null or length(rnote) < 3 then raise exception 'اختار القرار واكتب ملاحظة (3 حروف على الأقل)'; end if;
    if ok then
      deb := case when c.choice = 'asset' then '1211' else c.expense_account end;
      cre := case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end;
      if c.funding = 'store' then
        select * into mv from public.inventory_movements where id = c.movement_id;
        perform 1 from public.inventory_items where id = mv.item_id for update;
        if public.inventory_location_balance(mv.location_id, mv.item_id, mv.lot_id, false) < c.quantity then raise exception 'رصيد الصنف في المخزن أقل من الكمية'; end if;
        insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, note, created_by)
          values (mv.item_id, mv.location_id, mv.lot_id, 'issue', -c.quantity, mv.unit_cost, 'asset_classification', c.id,
                  case when c.choice = 'asset' then 'أصل ثابت — ' else 'مصروف — ' end || c.name, me);
      elsif c.funding = 'supplier' then
        insert into clinic_finance.supplier_events(supplier_id, amount, description)
          values (c.supplier_id, c.cost, case when c.choice = 'asset' then 'أصل ثابت على الحساب — ' else 'مصروف على الحساب — ' end || c.name || ' — فاتورة ' || c.supplier_ref);
      end if;
      nm := case when c.choice = 'asset' then 'أصل ثابت — ' else 'مصروف — ' end || c.name;
      perform clinic_finance.post('asset_classification', c.id, nm, case when c.funding = 'cash' then c.shift_id end, deb, cre, c.cost);
      if c.choice = 'asset' then
        months := round(c.life_years * 12)::int;
        insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by, review_note)
          values ('asset', c.name, 'AST-' || upper(left(replace(c.id::text, '-', ''), 12)), c.cost,
                  jsonb_build_object('months', months, 'residual', c.residual, 'start', c.start_date, 'method', c.funding, 'classification_id', c.id,
                    'asset_type', (select name from clinic_finance.asset_types where id = c.asset_type_id), 'life_years', c.life_years,
                    'default_years', c.default_years, 'rate', round(100 / c.life_years, 2), 'edit_reason', c.edit_reason),
                  c.created_by, c.token, 'approved', me, rnote)
          returning id into ar;
      end if;
    end if;
    update clinic_finance.asset_classifications set status = case when ok then 'approved' else 'rejected' end, reviewed_by = me, reviewed_at = now(),
      review_note = rnote, asset_request_id = ar where id = c.id returning * into c;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'asset_choice_review', c.id, jsonb_build_object('approve', ok, 'note', rnote));
    return clinic_finance.asset_choice_row(c);

  elsif p_action = 'type_save' then
    me := clinic_finance.require_access('create');
    yrs := nullif(p->>'life_years', '')::numeric; nm := btrim(coalesce(p->>'name', ''));
    if yrs is null or yrs <= 0 or yrs > 100 or yrs <> round(yrs, 2) then raise exception 'اكتب العمر بالسنين'; end if;
    if length(nm) < 2 then raise exception 'اكتب نوع الأصل'; end if;
    if nullif(p->>'id', '') is null then
      if exists (select 1 from clinic_finance.asset_types where lower(name) = lower(nm)) then raise exception 'النوع ده موجود'; end if;
      insert into clinic_finance.asset_types(name, life_years, sort, updated_by) values (nm, yrs, (select coalesce(max(sort), 0) + 1 from clinic_finance.asset_types), me) returning * into ty;
    else
      update clinic_finance.asset_types set name = nm, life_years = yrs, active = coalesce((p->>'active')::boolean, active), updated_by = me, updated_at = now()
       where id = (p->>'id')::uuid returning * into ty;
      if ty.id is null then raise exception 'النوع مش موجود'; end if;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'asset_type_save', ty.id, jsonb_build_object('name', ty.name, 'life_years', ty.life_years, 'active', ty.active));
    return jsonb_build_object('id', ty.id, 'name', ty.name, 'life_years', ty.life_years, 'rate', round(100 / ty.life_years, 2), 'active', ty.active);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
do $$
declare mk_u uuid := gen_random_uuid(); ck_u uuid := gen_random_uuid(); rc_u uuid := gen_random_uuid();
        ctx jsonb; ln record; bp jsonb; mk uuid; it uuid; rcp jsonb; nfix text; r jsonb; r2 jsonb; r3 jsonb; nt text; nt2 text; nt3 text; sup uuid; bal0 numeric; acct text; uses int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (mk_u, 'authenticated', 'authenticated', 'ae-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', now(), now()),
    (ck_u, 'authenticated', 'authenticated', 'ae-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', now(), now()),
    (rc_u, 'authenticated', 'authenticated', 'ae-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (mk_u, 'ae-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'super_admin', true),
    (ck_u, 'ae-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', 'تجربة معتمد (rollback)', 'general_manager', true),
    (rc_u, 'ae-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true);
  select id into mk from public.admins where user_id = mk_u;
  -- self-contained test data (rolled back): a throwaway supplier + item, received through the REAL direct supplier invoice
  begin
    insert into public.inventory_suppliers(name, active) values ('مورد تجربة (rollback) ' || left(mk_u::text, 8), true) returning id into sup;
    insert into public.inventory_items(name, base_unit, units_per_pack, created_by) values ('صنف تجربة أصول (rollback) ' || left(mk_u::text, 8), 'وحدة', 1, mk) returning id into it;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', mk_u::text, true);
    execute 'set local role authenticated';
    rcp := public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', sup, 'location_id', '00000000-0000-4000-8000-000000000001',
      'reference', 'DRY-AE-' || left(mk_u::text, 6), 'invoice_date', today, 'token', gen_random_uuid(),
      'lines', jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 3, 'package_cost', 10))));
    execute 'reset role';
    select m.* into ln from public.inventory_movements m join clinic_finance.supplier_receipts sr on m.reference_id = sr.order_id and m.created_at = sr.created_at
     where sr.id = (rcp->>'id')::uuid and m.item_id = it and m.movement_type = 'receipt';
    nfix := null;
  exception when others then
    nfix := sqlerrm;
    begin execute 'reset role'; exception when others then null; end;
  end;
  select a.code into acct from clinic_finance.accounts a where a.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like a.code || '%' and b.code <> a.code) order by a.code limit 1;
  insert into ae_result(step, ok, note) values ('00 test data: a throwaway supplier invoice line (3 units × 10) received through inventory_direct_invoice, a leaf expense account',
    nfix is null and ln.id is not null and acct is not null and clinic_finance.asset_line_free(ln.id) = 3, coalesce(nfix, acct));
  if nfix is not null or ln.id is null or acct is null then return; end if;

  -- 01 reception refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_asset_choice('context', '{}'); nt := 'ALLOWED'; exception when others then nt := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  insert into ae_result(step, ok, note) values ('01 reception: refused', nt like '42501%', nt);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_u::text, true);
  execute 'set local role authenticated';
  ctx := public.clinic_finance_asset_choice('context', jsonb_build_object('movement_id', ln.id));
  select t into bp from jsonb_array_elements(ctx->'types') t where t->>'name' = 'جهاز ضغط إلكتروني';
  -- 02 refusals first
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'store', 'movement_id', ln.id, 'quantity', 1,
    'asset_type_id', bp->>'id', 'life_years', 3, 'start_date', today, 'token', gen_random_uuid())); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'store', 'movement_id', ln.id, 'quantity', 1e9,
    'asset_type_id', bp->>'id', 'start_date', today, 'token', gen_random_uuid())); nt2 := 'ALLOWED'; exception when others then nt2 := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'expense', 'funding', 'bank', 'cost', 1, 'name', 'تجربة',
    'expense_account', '05', 'token', gen_random_uuid())); nt3 := 'ALLOWED'; exception when others then nt3 := sqlerrm; end;
  insert into ae_result(step, ok, note) values ('02 refused: edited rate without a reason, quantity over the line, a header expense account',
    nt like '%سبب تعديل المعدل%' and nt2 like '%أكبر من المتاح%' and nt3 like '%حساب المصروف%', nt || ' | ' || nt2 || ' | ' || nt3);
  insert into ae_result(step, ok, note) values ('03 31 seeded types; BP device 6 years / 16.67%', jsonb_array_length(ctx->'types') = 31 and (bp->>'life_years')::numeric = 6 and (bp->>'rate')::numeric = 16.67, bp::text);
  r := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'store', 'movement_id', ln.id, 'quantity', 1, 'name', 'تجربة أصل (rollback)',
    'asset_type_id', bp->>'id', 'life_years', 3, 'edit_reason', 'تجربة تعديل المعدل', 'start_date', today, 'token', gen_random_uuid()));
  r2 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'supplier', 'supplier_id', sup, 'supplier_ref', 'DRY-1', 'cost', 1,
    'name', 'تجربة أصل آجل (rollback)', 'asset_type_id', bp->>'id', 'start_date', today, 'token', gen_random_uuid()));
  r3 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'expense', 'funding', 'bank', 'cost', 1, 'name', 'تجربة مصروف (rollback)',
    'expense_account', acct, 'token', gen_random_uuid()));
  begin perform public.clinic_finance_asset_choice('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'اعتماد نفسي')); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  execute 'reset role';
  insert into ae_result(step, ok, note) values ('04 requests saved (edited rate shown default vs edited), the maker cannot approve',
    (r->>'edited')::boolean and (r->>'default_years')::numeric = 6 and (r->>'life_years')::numeric = 3 and nt <> 'ALLOWED', nt);

  bal0 := clinic_finance.supplier_balance(sup);
  select count(*) into uses from clinic_finance.entries where source = 'inventory_usage';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ck_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ck_u::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_asset_choice('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'معتمد تجربة'));
  r2 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', r2->>'id', 'approve', true, 'note', 'معتمد تجربة'));
  r3 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', r3->>'id', 'approve', true, 'note', 'معتمد تجربة'));
  execute 'reset role';
  insert into ae_result(step, ok, note) values ('05 postings: store asset 1211/1131, supplier asset 1211/2111, bank expense acct/1112',
    (select count(*) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'asset_classification'
      and (e.source_id, l.account) in (((r->>'id')::uuid, '1211'), ((r->>'id')::uuid, '1131'), ((r2->>'id')::uuid, '1211'), ((r2->>'id')::uuid, '2111'), ((r3->>'id')::uuid, acct), ((r3->>'id')::uuid, '1112'))) = 6, null);
  insert into ae_result(step, ok, note) values ('06 the store issue left the receipt store and did NOT also post 5123',
    exists (select 1 from public.inventory_movements x where x.reference_type = 'asset_classification' and x.reference_id = (r->>'id')::uuid and x.location_id = ln.location_id and x.quantity_delta = -1)
    and (select count(*) from clinic_finance.entries where source = 'inventory_usage') = uses, null);
  insert into ae_result(step, ok, note) values ('07 the supplier balance went up by 1.00', clinic_finance.supplier_balance(sup) = bal0 + 1, bal0 || ' → ' || clinic_finance.supplier_balance(sup));
  insert into ae_result(step, ok, note) values ('08 both assets are in the asset register (approved, months 36 / 72, rate kept)',
    (select count(*) from clinic_finance.business_requests b where b.kind = 'asset' and b.status = 'approved' and b.reference in (r->>'asset_ref', r2->>'asset_ref')
       and (b.payload->>'months')::int = case when b.reference = r->>'asset_ref' then 36 else 72 end) = 2 and r3->>'asset_ref' is null, r->>'asset_ref');
  -- 09 rates table edit (maker), INFO about a type edit
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_u::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_asset_choice('type_save', jsonb_build_object('name', 'تجربة نوع (rollback)', 'life_years', 4));
  execute 'reset role';
  insert into ae_result(step, ok, note) values ('09 a finance login adds a type (rate 25%)', (r->>'rate')::numeric = 25, r::text);
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from ae_result order by n;
rollback;
