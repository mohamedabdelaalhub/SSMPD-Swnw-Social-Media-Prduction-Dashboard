// PGlite stand for «صفحة المورد» (20261224400000) and «اللي علينا واللي لينا» (20261224410000): the shared supplier fixture with the REAL supplier migrations on top (invoices,
// payment by invoice and cheques, return by invoice, opening balance as a payable line, withholding), and an invented set of suppliers at ages counted from today.
const fs = require('fs');
const { SCHEMA, FIN, COMMAND, U } = require('./supplier-invoices.cjs');
const read = f => fs.readFileSync(__dirname + '/../../' + f, 'utf8');
const MIGS = ['20261216410000_supplier_invoices_view', '20261216420000_supplier_pay_by_invoice_cheques', '20261216430000_supplier_return_by_invoice'];
const EXTRA = `create function clinic_finance.supplier_command_pre_opening(text,jsonb,uuid) returns uuid language sql as $$select null::uuid$$;
  alter table public.inventory_suppliers add column phone text not null default '', add column notes text not null default '', add column created_by uuid;
  create function public.inventory_can_manage() returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role in ('accountant','financial_manager','general_manager','super_admin'))$$;
  ${read('supabase/migrations/202610160001_inventory_lots_suppliers.sql').match(/create or replace function public\.inventory_save_supplier[\s\S]*?end \$\$;/)[0]}
  alter table public.admins add column user_id uuid unique default gen_random_uuid(), add column email text;
  insert into clinic_finance.accounts values ('2141','ضرائب مستقطعة مستحقة','liability') on conflict do nothing;
  create function public.is_supervisor() returns boolean language sql stable as $$select coalesce(current_setting('t.sup',true),'')='1'$$;
  create function clinic_finance.sees_default_branch() returns boolean language sql stable as $$select coalesce(current_setting('t.other_branch',true),'')<>'1'$$;
  create table clinic_finance.drawer_requests(id uuid primary key default gen_random_uuid(),kind text not null,supplier_id uuid,amount numeric(14,2),reason text,requested_by uuid,requested_at timestamptz not null default now(),status text not null default 'pending',review_note text);
  create function clinic_finance.employee_advance(text) returns numeric language sql as $$select 0::numeric$$;
  create table clinic_finance.drawer_pay_less(request_id uuid primary key,approved_amount numeric,paid_amount numeric,note text);
  ${(t => t.slice(t.indexOf('create function clinic_finance.drawer_row_merge'), t.indexOf('revoke all on function clinic_finance.drawer_row_merge')))(read('supabase/migrations/20261127140000_review_before_money.sql'))}
  create schema auth; create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select coalesce(nullif(current_setting('t.me',true),'')::uuid,(select a.id from public.admins a where a.user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid))$$;
  create function public.ro_wall() returns trigger language plpgsql as $$begin return coalesce(new,old);end$$;
  create function public.ro_wall_attach() returns integer language plpgsql as $$declare r record;n int:=0;begin for r in select c.oid::regclass t from pg_class c join pg_namespace s on s.oid=c.relnamespace where c.relkind='r' and s.nspname in ('public','clinic_finance') and not exists(select 1 from pg_trigger g where g.tgrelid=c.oid and g.tgname='_ro_wall') loop execute format('create trigger _ro_wall before insert or update or delete on %s for each row execute function public.ro_wall()',r.t);n:=n+1;end loop;return n;end$$;
  create schema storage; create table storage.buckets(id text primary key,name text,public boolean); insert into storage.buckets values('payment-proofs','payment-proofs',false);
  create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text); alter table storage.objects enable row level security;
  grant usage on schema storage to authenticated; grant select,insert on storage.objects to authenticated;`;
const PEOPLE = `insert into public.admins(id,name,role) values('${U(1)}','محاسب تجربة','accountant'),('${U(2)}','مدير مالي تجربة','financial_manager'),('${U(3)}','استقبال تجربة','reception'),('${U(4)}','مخزن تجربة','store_keeper'),('${U(5)}','مدير تجربة','super_admin');`;

const at = d => `((now() at time zone 'Africa/Cairo')::date - ${d} + time '12:00') at time zone 'Africa/Cairo'`;
const day = d => `((now() at time zone 'Africa/Cairo')::date - ${d})`;
let n = 1000; const id = () => U(++n);
const q = v => v == null ? 'null' : `'${String(v).replace(/'/g, "''")}'`;
// one supplier invoice of the given lines [item, quantity, unit cost], received on its day
function invoice(sup, ref, ago, lines, url) {
  const rid = id(), ord = id(), mv = lines.map(() => id()), tot = lines.reduce((t, l) => t + l[1] * l[2], 0);
  return { id: rid, mv, sql: `insert into public.inventory_requests(id,request_type,status,requester_id,supplier_name) values('${ord}','purchase','completed','${U(4)}','x');
    insert into clinic_finance.supplier_receipts(id,supplier_id,order_id,reference,created_by,created_at,invoice_date,document_url,invoice_total) values('${rid}','${sup}','${ord}',${q(ref)},'${U(4)}',${at(ago)},${day(ago)},${q(url || '')},${tot});` +
    lines.map((l, i) => `insert into public.inventory_movements(id,item_id,movement_type,quantity_delta,unit_cost,reference_type,reference_id,created_at,location_id) values('${mv[i]}','${l[0]}','receipt',${l[1]},${l[2]},'purchase','${ord}',${at(ago)},'${U(30)}');
      insert into clinic_finance.supplier_events(supplier_id,movement_id,amount,description,created_at) values('${sup}','${mv[i]}',${l[1] * l[2]},'توريد أمر شراء',${at(ago)});`).join('') };
}
// a payment; o = { method, ref, status, note, links: [[receipt or opening id, amount, 'opening'?]], cheque: [no, bank, due days from today, status], wht: [base, amount, seq] }
function payment(sup, amount, ago, o = {}) {
  const pid = o.id || id(), st = o.status || 'approved';
  return { id: pid, sql: `insert into clinic_finance.supplier_actions(id,kind,supplier_id,amount,method,reference,note,created_by,created_at,status,reviewed_by,reviewed_at,review_note) values('${pid}',${q(o.kind || 'supplier_payment')},'${sup}',${amount},${q(o.method || 'bank')},${q(o.ref || 'TRX-' + n)},'تجربة','${U(1)}',${at(ago)},'${st}',${st === 'pending' ? 'null,null,null' : `'${U(2)}',${at(ago)},${q(o.why)}`});` +
    (o.links || []).map(l => `insert into clinic_finance.supplier_payment_invoices(action_id,${l[2] ? 'opening_id' : 'receipt_id'},amount,created_by) values('${pid}','${l[0]}',${l[1]},'${U(1)}');`).join('') +
    (o.cheque ? `insert into clinic_finance.supplier_cheques(action_id,cheque_no,bank_name,due_date,payee,status) values('${pid}',${q(o.cheque[0])},${q(o.cheque[1])},${day(-o.cheque[2])},'المورد','${o.cheque[3] || 'open'}');` : '') +
    (o.wht ? `insert into clinic_finance.supplier_wht(action_id,supplier_id,kind,rate,paid,base,amount,supplier_tax_no,notice_year,notice_seq,notice_no,issued_at,created_by) values('${pid}','${sup}','supplies',1,${amount},${o.wht[0]},${o.wht[1]},'000-000-000',2026,${o.wht[2]},'WHT-2026-${String(o.wht[2]).padStart(6, '0')}',${at(ago)},'${U(1)}');` : '') };
}
function ret(sup, inv, line, qty, cost, ago, status, why) {
  const rid = id(), bat = id();
  return `insert into clinic_finance.supplier_return_batches(id,receipt_id,reason,created_by,token,created_at) values('${bat}','${inv.id}','تجربة','${U(1)}','${bat}',${at(ago)});insert into clinic_finance.supplier_actions(id,payload,kind,supplier_id,movement_id,quantity,reference,note,created_by,created_at,status,reviewed_by,reviewed_at,review_note) values('${rid}','{"batch":"${bat}"}','supplier_return','${sup}','${inv.mv[line]}',${qty},'مرتجع فاتورة','تجربة','${U(1)}',${at(ago)},'${status}',${status === 'pending' ? 'null,null,null' : `'${U(2)}',${at(ago)},${q(why)}`});` +
    (status === 'approved' ? `insert into clinic_finance.supplier_events(supplier_id,amount,description,created_at) values('${sup}',${-qty * cost},'مرتجع للمورد — مرتجع فاتورة',${at(ago)});` : '');
}
const event = (sup, amount, ago, text) => `insert into clinic_finance.supplier_events(supplier_id,amount,description,created_at) values('${sup}',${amount},${q(text)},${at(ago)});`;
function opening(sup, amount, ago, dir, ref) {
  const oid = id();
  return { id: oid, sql: `insert into clinic_finance.supplier_actions(id,kind,supplier_id,amount,reference,note,payload,created_by,created_at,status,reviewed_by,reviewed_at) values('${oid}','supplier_opening','${sup}',${amount},${q(ref)},'رصيد افتتاحي',jsonb_build_object('direction','${dir}','as_of',${day(ago)}),'${U(1)}',${at(ago)},'approved','${U(2)}',${at(ago)});` +
    event(sup, dir === 'payable' ? amount : -amount, ago, 'رصيد افتتاحي — ' + ref) };
}
// the drawn data: six suppliers, 93,300 owed and 2,200 owed to us
const S = { amal: U(501), noor: U(502), delta: U(503), books: U(504), salam: U(505), care: U(506) }, IT = { glove: U(20), syringe: U(21), gauze: U(22), box: U(23) };
function drawn() {
  const out = [`insert into public.inventory_suppliers(id,name,phone,tax_registration_no) values('${S.amal}','الأمل للأدوية','',''),('${S.noor}','النور للمستلزمات الطبية','0100 000 0000','000-000-000'),('${S.delta}','دلتا لاب للتحاليل','',''),('${S.books}','مكتبة الحروف','',''),('${S.salam}','السلام للأشعة','',''),('${S.care}','كير ميديكال','','');
    insert into public.inventory_items(id,name,base_unit) values('${IT.glove}','جوانتي لاتكس','علبة'),('${IT.syringe}','سرنجة 5 سم','علبة'),('${IT.gauze}','شاش معقم','رول'),('${IT.box}','توريد متنوع','وحدة');
    insert into public.inventory_locations(id,name) values('${U(30)}','مخزن تجربة');`];
  const add = x => { out.push(typeof x === 'string' ? x : x.sql); return x; };
  const inv = {};
  inv.a1 = add(invoice(S.amal, '3301', 60, [[IT.box, 12000, 1]])); inv.a2 = add(invoice(S.amal, '3340', 40, [[IT.box, 14000, 1]])); inv.a3 = add(invoice(S.amal, '3398', 12, [[IT.box, 15250, 1]]));
  inv.a0 = add(invoice(S.amal, '3288', 75, [[IT.box, 12000, 1]])); add(payment(S.amal, 12000, 14, { ref: 'TRX-A', links: [[inv.a0.id, 12000]] }));
  inv.n1 = add(invoice(S.noor, '4471', 70, [[IT.syringe, 80, 210], [IT.box, 1400, 1]], 'https://example.test/4471')); inv.n2 = add(invoice(S.noor, '4518', 58, [[IT.glove, 60, 135], [IT.box, 1500, 1]], 'https://example.test/4518'));
  inv.n3 = add(invoice(S.noor, '4602', 46, [[IT.gauze, 500, 38.5], [IT.box, 1500, 1], [IT.box, 3750, 1]])); inv.n4 = add(invoice(S.noor, '4655', 27, [[IT.syringe, 50, 210], [IT.box, 900, 1], [IT.box, 1000, 1]], 'https://example.test/4655'));
  inv.n5 = add(invoice(S.noor, '4710', 9, [[IT.glove, 50, 142], [IT.box, 200, 1]], 'https://example.test/4710'));
  const P = { p1: add(payment(S.noor, 18200, 52, { ref: 'TRX-31', links: [[inv.n1.id, 18200]], wht: [18200, 182, 12] })), p2: add(payment(S.noor, 9600, 39, { method: 'instapay', ref: 'IP-38', links: [[inv.n2.id, 9600]] })),
    free: add(payment(S.noor, 5000, 36, { method: 'cash', ref: 'سداد نقدي' })), chq: add(payment(S.noor, 8000, 24, { method: 'cheque', ref: 'شيك 000418', links: [[inv.n3.id, 8000]], cheque: ['000418', 'بنك تجربة', 12] })),
    no: add(payment(S.noor, 15000, 4, { ref: 'TRX-44', status: 'rejected', why: 'صورة الفاتورة مش مرفقة', links: [[inv.n3.id, 15000]] })) };
  add(ret(S.noor, inv.n3, 1, 1500, 1, 42, 'approved')); add(ret(S.noor, inv.n4, 1, 900, 1, 2, 'pending'));
  inv.d1 = add(invoice(S.delta, '771', 20, [[IT.box, 23400, 1]])); add(payment(S.delta, 4500, 12, { ref: 'TRX-D1', links: [[inv.d1.id, 4500]] })); P.wait = add(payment(S.delta, 6000, 1, { ref: 'TRX-D2', status: 'pending', links: [[inv.d1.id, 6000]] }));
  inv.b1 = add(invoice(S.books, '90', 15, [[IT.box, 3450, 1]]));
  inv.s1 = add(invoice(S.salam, '15', 40, [[IT.box, 6800, 1]])); P.over = add(payment(S.salam, 9000, 22, { ref: 'TRX-S', links: [[inv.s1.id, 6800]] }));
  inv.c1 = add(invoice(S.care, '8', 50, [[IT.box, 3100, 1]])); add(payment(S.care, 3100, 23, { ref: 'TRX-C', links: [[inv.c1.id, 3100]] }));
  return { sql: out.join('\n'), inv, P };
}
async function stand(db, more = []) {
  for (const s of [SCHEMA, PEOPLE, FIN, COMMAND, ...MIGS.map(f => read('supabase/migrations/' + f + '.sql')), EXTRA, `alter table clinic_finance.supplier_actions add constraint supplier_actions_kind_check check (kind in ('supplier_payment','supplier_refund','supplier_return','patient_return','supplier_opening'));`,
    read('supabase/migrations/20261217020000_supplier_pay_opening.sql'), read('supabase/migrations/20261220050000_supplier_pay_amount_wht.sql'), ...more]) await db.exec(s);
  await db.exec('grant usage on schema clinic_finance to authenticated');
  return db;
}
// what 20261224390000 (a drawer payment names its invoice) changes of what the page reads: the request's invoices, held on the invoice while it waits, and named on its row
const DRAWER_NAMES = `create table clinic_finance.drawer_request_invoices(id uuid primary key default gen_random_uuid(),request_id uuid,receipt_id uuid,opening_id uuid,ord int,amount numeric(14,2));
  create function clinic_finance.drawer_invoice_reserved(p_target uuid) returns numeric language sql stable security definer set search_path=pg_catalog,public as $$
    select coalesce(sum(i.amount),0) from clinic_finance.drawer_request_invoices i join clinic_finance.drawer_requests q on q.id=i.request_id where (i.receipt_id=p_target or i.opening_id=p_target) and q.status in ('pending','first_ok','approved')$$;
  do $do$ declare r record;d text;begin for r in select * from (values
    ('clinic_finance.supplier_invoice_rows()',$a$coalesce(pay.reserved, 0)$a$,$b$coalesce(pay.reserved, 0) + clinic_finance.drawer_invoice_reserved(rc.id)$b$),
    ('clinic_finance.supplier_opening_reserved(uuid)',$a$select coalesce(sum(a.amount), 0) from$a$,$b$select clinic_finance.drawer_invoice_reserved(p_id) + coalesce(sum(a.amount), 0) from$b$),
    ('clinic_finance.supplier_opening_open(uuid)',$a$select o.amount - coalesce((select$a$,$b$select o.amount - clinic_finance.drawer_invoice_reserved(p_id) - coalesce((select$b$)) v(fn,a,b) loop
      d:=pg_get_functiondef(r.fn::regprocedure);if position(r.a in d)=0 then raise exception 'anchor %',r.fn;end if;execute replace(d,r.a,r.b);end loop;end $do$;
  alter function clinic_finance.drawer_row_merge(jsonb) rename to drawer_row_merge_before_invoices;
  create function clinic_finance.drawer_row_merge(j jsonb) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
    select clinic_finance.drawer_row_merge_before_invoices(j)||jsonb_build_object('invoices',(select coalesce(jsonb_agg(jsonb_build_object('reference',coalesce(z.reference,'رصيد افتتاحي'),'amount',i.amount) order by i.ord),'[]'::jsonb)
      from clinic_finance.drawer_request_invoices i left join clinic_finance.supplier_receipts z on z.id=i.receipt_id where i.request_id=(j->>'id')::uuid))$$;`;
module.exports = { DRAWER_NAMES, stand, drawn, invoice, payment, ret, event, opening, S, IT, U, read, at, day };
