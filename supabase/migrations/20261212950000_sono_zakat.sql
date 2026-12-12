-- تاب «زكاة المال» في لوحة مؤشرات الاستثمار (طلب محمد 2026-12-12، وافق على العينة: «طبّقها»).
-- جدولين جداد بس في مخطط legacy_dashboard، ومفيش أي جدول موجود بيتغيّر ومفيش بيانات بتتمسح.
--   zakat_settings: صف واحد (id = 1): سعر جرام الدهب عيار 21 (للنصاب = 85 جرام) وأمواله (كاش/بنك، أرباح سونو، زمزم، دهب وكريبتو، ديون).
--   zakat_payments: كل دفعة زكاة بيطلعها خلال السنة (تاريخها، المبلغ بعملته، سعر الصرف، قيمتها بالجنيه، الحول اللي بتتحسب له).
-- القراءة والكتابة للسوبر أدمن/المالك بس (legacy_dashboard.is_super()) — مفيش منح لحد تاني.
-- التراجع: supabase/rollbacks/20261212950000_sono_zakat.rollback.sql
begin;
do $$ begin
 if to_regprocedure('legacy_dashboard.is_super()') is null then
  raise exception 'شغّل الملف ده على قاعدة الداشبورد اللي فيها legacy_dashboard.is_super()';
 end if;
end $$;

create table if not exists legacy_dashboard.zakat_settings (
  id integer primary key default 1,
  gold_price_g21 numeric not null default 0 check (gold_price_g21 >= 0),
  gold_price_date date,
  assets jsonb not null default '[]'::jsonb,
  include_amida boolean not null default true,
  updated_at timestamptz not null default now(),
  constraint zakat_settings_one_row check (id = 1)
);

create table if not exists legacy_dashboard.zakat_payments (
  id uuid primary key default gen_random_uuid(),
  paid_on date not null,
  amount numeric not null check (amount > 0),
  currency text not null default 'EGP' check (currency in ('EGP','USD','AED')),
  fx_rate numeric not null default 1 check (fx_rate > 0),
  amount_egp numeric not null check (amount_egp > 0),
  hawl_year integer not null check (hawl_year between 1400 and 1600),
  note text,
  created_by text,
  created_at timestamptz not null default now()
);
create index if not exists zakat_payments_hawl_idx on legacy_dashboard.zakat_payments (hawl_year, paid_on);

alter table legacy_dashboard.zakat_settings enable row level security;
alter table legacy_dashboard.zakat_payments enable row level security;

drop policy if exists "zakat super settings" on legacy_dashboard.zakat_settings;
create policy "zakat super settings" on legacy_dashboard.zakat_settings for all
  using (legacy_dashboard.is_super()) with check (legacy_dashboard.is_super());
drop policy if exists "zakat super payments" on legacy_dashboard.zakat_payments;
create policy "zakat super payments" on legacy_dashboard.zakat_payments for all
  using (legacy_dashboard.is_super()) with check (legacy_dashboard.is_super());

revoke all on legacy_dashboard.zakat_settings, legacy_dashboard.zakat_payments from anon;
grant select, insert, update, delete on legacy_dashboard.zakat_settings, legacy_dashboard.zakat_payments to authenticated;
commit;
