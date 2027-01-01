// What 20261224350000_patient_pays_now changes besides the arrival answer, as it is live: the cross-shift request, the custom package, the review
// window. After helpers/collect-share-db.cjs + 20261224220000; used by the SQL and the UI test.
const {mig}=require('./entity-kinds-db.cjs');
module.exports=async function(db){
 await db.exec("create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, kind text not null check (kind in ('booking_today','arrived')), appointment_id uuid, archive_patient_id uuid, title text not null, created_at timestamptz not null default now(), read_at timestamptz);create table if not exists admin_extra_roles(admin_id uuid, role text)");
 await db.exec(mig('20261217600000_cross_shift_collect'));await db.exec(mig('20261213990000_custom_package_request'));
 const rv=mig('20261127140000_review_before_money'),fn=rv.slice(rv.search(/create (or replace )?function public\.clinic_reception_collect_review/));await db.exec('set check_function_bodies=off');await db.exec(fn.slice(0,fn.indexOf('$$;',fn.indexOf('$$')+2)+3));await db.exec('grant execute on function public.clinic_reception_collect_review(uuid,uuid) to authenticated');
};
