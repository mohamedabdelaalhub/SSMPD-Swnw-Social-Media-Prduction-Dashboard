-- READ-ONLY columns check for PR #1643 («خصم رأس السنة», 20261219500000 + tests/new-year-derm-discount-live-rollback.sql).
-- Columns only (information_schema), no data. Every (table, column) the migration / rollback / live dry-run reads or writes;
-- `present` must be true on every row (the only intended «false» rows: the 4 columns the migration ADDS — marked added_by_migration).
with need(tbl_schema, tbl, col, added_by_migration) as (values
  ('public','admins','id',false),('public','admins','user_id',false),('public','admins','role',false),('public','admins','active',false),('public','admins','created_at',false),('public','admins','name',false),
  ('public','admin_extra_roles','admin_id',false),('public','admin_extra_roles','role',false),
  ('public','pricing_services','id',false),('public','pricing_services','base_price',false),('public','pricing_services','supplies_used',false),('public','pricing_services','profit_margin_percent',false),('public','pricing_services','category',false),
  ('public','pricing_supplies','id',false),('public','pricing_supplies','package_price',false),('public','pricing_supplies','units_per_package',false),
  ('clinic_reception','workspaces','id',false),('clinic_reception','workspaces','mode',false),('clinic_reception','workspaces','branch_id',false),
  ('clinic_reception','members','workspace_id',false),('clinic_reception','members','admin_id',false),('clinic_reception','members','capabilities',false),
  ('clinic_reception','providers','id',false),('clinic_reception','providers','workspace_id',false),('clinic_reception','providers','active',false),('clinic_reception','providers','name',false),
  ('clinic_reception','patients','id',false),('clinic_reception','patients','workspace_id',false),('clinic_reception','patients','file_no',false),('clinic_reception','patients','name',false),('clinic_reception','patients','phone',false),('clinic_reception','patients','created_by',false),
  ('clinic_reception','services','id',false),('clinic_reception','services','workspace_id',false),('clinic_reception','services','active',false),('clinic_reception','services','code',false),('clinic_reception','services','name',false),
  ('clinic_reception','services','department',false),('clinic_reception','services','price',false),('clinic_reception','services','pricing_evidence',false),('clinic_reception','services','pricing_service_id',false),('clinic_reception','services','is_home',false),
  ('clinic_reception','appointments','id',false),('clinic_reception','appointments','workspace_id',false),('clinic_reception','appointments','patient_id',false),('clinic_reception','appointments','provider_id',false),
  ('clinic_reception','appointments','service_id',false),('clinic_reception','appointments','starts_at',false),('clinic_reception','appointments','ends_at',false),('clinic_reception','appointments','status',false),
  ('clinic_reception','appointments','created_by',false),('clinic_reception','appointments','package_id',false),('clinic_reception','appointments','payer_kind',false),('clinic_reception','appointments','discount_kind',false),
  ('clinic_reception','appointments','discount_percent',false),('clinic_reception','appointments','discount_reason',false),('clinic_reception','appointments','discount_by',false),('clinic_reception','appointments','discount_staff_id',false),
  ('clinic_reception','appointments','discount_proof_text',false),
  ('clinic_reception','appointments','discount_campaign',true),('clinic_reception','appointments','discount_label',true),
  ('clinic_reception','visits','id',false),('clinic_reception','visits','workspace_id',false),('clinic_reception','visits','appointment_id',false),('clinic_reception','visits','patient_id',false),
  ('clinic_reception','visits','status',false),('clinic_reception','visits','opened_by',false),('clinic_reception','visits','opened_at',false),
  ('clinic_reception','orders','id',false),('clinic_reception','orders','workspace_id',false),('clinic_reception','orders','visit_id',false),('clinic_reception','orders','service_id',false),('clinic_reception','orders','provider_id',false),
  ('clinic_reception','orders','quantity',false),('clinic_reception','orders','price',false),('clinic_reception','orders','discount',false),('clinic_reception','orders','snapshot',false),('clinic_reception','orders','status',false),
  ('clinic_reception','orders','created_by',false),('clinic_reception','orders','created_at',false),('clinic_reception','orders','entitlement_id',false),
  ('clinic_reception','orders','discount_label',true),('clinic_reception','orders','discount_campaign',true),
  ('clinic_reception','discount_requests','id',false),('clinic_reception','discount_requests','workspace_id',false),('clinic_reception','discount_requests','order_id',false),('clinic_reception','discount_requests','percent',false),
  ('clinic_reception','discount_requests','reason',false),('clinic_reception','discount_requests','created_by',false),('clinic_reception','discount_requests','reviewed_by',false),('clinic_reception','discount_requests','status',false),
  ('clinic_reception','audit','workspace_id',false),('clinic_reception','audit','actor_id',false),('clinic_reception','audit','action',false),('clinic_reception','audit','entity_id',false),('clinic_reception','audit','detail',false),
  ('clinic_reception','packages','id',false),('clinic_reception','packages','workspace_id',false),('clinic_reception','packages','purchased_at',false),
  ('clinic_reception','line_reliefs','order_id',false),('clinic_reception','line_reliefs','status',false),
  ('clinic_reception','order_quotes','order_id',false))
select n.tbl_schema || '.' || n.tbl table_name, n.col, n.added_by_migration,
       exists (select 1 from information_schema.columns c where c.table_schema = n.tbl_schema and c.table_name = n.tbl and c.column_name = n.col) present
  from need n order by present, table_name, n.col;
