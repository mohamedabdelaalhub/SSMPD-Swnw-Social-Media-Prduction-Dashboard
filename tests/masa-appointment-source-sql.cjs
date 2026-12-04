// ci:fast
// 20261202200000: Masa's booking method reaches clinic_reception.appointments.source (only an 'unknown' one, only booked/arrived
// unless asked), clinido → clinidu, backfill at apply, triggers never block, rollback restores everything.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const f=n=>fs.readFileSync(n,'utf8');
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;
  create table public.admins(id uuid primary key,user_id uuid,active boolean default true);
  insert into public.admins values('00000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-0000000000aa',true);
  create table clinic_reception.auto_book_settings(id boolean primary key default true,enabled boolean,system_admin_id uuid);
  insert into clinic_reception.auto_book_settings values(true,true,'00000000-0000-0000-0000-00000000000a');
  create table clinic_reception.auto_time_saved_defs(name text primary key,def text not null);
  create table clinic_reception.providers(id uuid primary key,name text);
  create table clinic_reception.masa_bookings(official_booking_id text primary key,workspace_id uuid,provider_id uuid,starts_at timestamptz,status text default 'active',patient_name text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,status text not null default 'booked',source text not null default 'unknown',source_evidence text not null default 'unknown',starts_at timestamptz default now());
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text,external_id text,official_booking_id text,appointment_id uuid references clinic_reception.appointments(id),day date);
  create table clinic_reception.audit(id bigint generated always as identity primary key,workspace_id uuid not null,actor_id uuid not null,action text not null,entity_id uuid,created_at timestamptz default now(),detail jsonb not null default '{}');
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin return gen_random_uuid();end$$;
  create function public.clinic_reception_fallback_api(p_op text,p_payload jsonb) returns jsonb language plpgsql security definer as $$
  declare it jsonb;begin
    if p_op='masa_import' then for it in select value from jsonb_array_elements(p_payload->'items') loop
      insert into clinic_reception.masa_bookings(official_booking_id,workspace_id,starts_at,patient_name)
        values(it->>'official_booking_id','11111111-1111-1111-1111-111111111111',now(),it->>'patient_name')
        on conflict(official_booking_id) do update set patient_name=excluded.patient_name;end loop;
      return jsonb_build_object('ok',true);end if;
    return jsonb_build_object('ok',true,'op',p_op);end$$;`);
 const ws='11111111-1111-1111-1111-111111111111';
 await db.exec(f('supabase/migrations/20261201250000_masa_booking_source.sql'));
 const imp=items=>one("select public.clinic_reception_fallback_api('masa_import',$1::jsonb) r",[JSON.stringify({items})]);
 const appt=async(status='booked',source='unknown')=>(await one('insert into clinic_reception.appointments(workspace_id,status,source) values($1,$2,$3) returning id',[ws,status,source])).id;
 const link=async(masa,a)=>(await one("insert into clinic_reception.external_bookings(source,external_id,appointment_id) values('masa',$1,$2) returning id",[masa,a])).id;
 const src=async id=>(await one('select source from clinic_reception.appointments where id=$1',[id])).source;
 // state BEFORE: an old 'clinido' row, unknown appointments with a known Masa method (booked / completed), one staff-set source
 await imp([{official_booking_id:'B1',booking_method_id:6},{official_booking_id:'B2',booking_method_id:11},{official_booking_id:'B3',booking_method_id:12},
   {official_booking_id:'B4',booking_method_id:20,booking_method:'د. فلان'},{official_booking_id:'B5',booking_method_id:6},{official_booking_id:'B6',booking_method_id:999}]);
 assert.equal((await one("select source_kind from clinic_reception.masa_bookings where official_booking_id='B2'")).source_kind,'clinido');
 const a1=await appt(),a2=await appt('arrived'),a3=await appt('completed'),a4=await appt(),a5=await appt('booked','facebook'),a6=await appt();
 for(const [m,a] of [['B1',a1],['B2',a2],['B3',a3],['B4',a4],['B5',a5],['B6',a6]])await link(m,a);
 const M=f('supabase/migrations/20261202200000_masa_appointment_source.sql');
 await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // backfill
 assert.equal(await src(a1),'vezeeta');assert.equal(await src(a2),'clinidu');
 assert.equal(await src(a3),'unknown','completed visit is not touched by the backfill');
 assert.equal(await src(a4),'referral');assert.equal(await src(a5),'facebook','staff-set source kept');assert.equal(await src(a6),'unknown');
 assert.equal((await one("select source_kind from clinic_reception.masa_bookings where official_booking_id='B2'")).source_kind,'clinidu');
 assert.equal((await one("select source_evidence from clinic_reception.appointments where id=$1",[a1])).source_evidence,'unknown');
 const au=await one("select count(*)::int n, min(detail->>'via') via from clinic_reception.audit where action='masa_source_applied'");assert.deepEqual(au,{n:3,via:'backfill'});
 // going forward 1: Masa booking with method already known → auto-booked appointment gets it at link time
 await imp([{official_booking_id:'N1',booking_method_id:12}]);const n1=await appt();await link('N1',n1);assert.equal(await src(n1),'akshef');
 // going forward 2: booked first, method arrives on a later import
 await imp([{official_booking_id:'N2'}]);const n2=await appt();await link('N2',n2);assert.equal(await src(n2),'unknown');
 await imp([{official_booking_id:'N2',booking_method_id:11}]);assert.equal(await src(n2),'clinidu');
 // agent sends the old spelling as source_kind
 await imp([{official_booking_id:'N3',source_kind:'clinido'}]);const n3=await appt();await link('N3',n3);assert.equal(await src(n3),'clinidu');
 // a whatsapp external booking tied to a Masa official id
 await imp([{official_booking_id:'N4',booking_method_id:5}]);const n4=await appt();
 await q("insert into clinic_reception.external_bookings(source,external_id,official_booking_id,appointment_id) values('whatsapp','wa-1','N4',$1)",[n4]);assert.equal(await src(n4),'phone');
 // explicit include_done for a completed visit (used by the correction flow / owner decision only)
 const e3=(await one("select id from clinic_reception.external_bookings where appointment_id=$1",[a3])).id;
 assert.equal((await one('select clinic_reception.masa_apply_source($1,false) r',[e3])).r,'done');
 // a failing write never blocks the booking link
 await db.exec(`create function t_block() returns trigger language plpgsql as $$begin raise exception 'blocked';end$$;
   create trigger t_block before update on clinic_reception.appointments for each row execute function t_block();`);
 await imp([{official_booking_id:'N5',booking_method_id:6}]);const n5=await appt();await link('N5',n5);assert.equal(await src(n5),'unknown');
 await db.exec('drop trigger t_block on clinic_reception.appointments');
 // rollback
 await q("update clinic_reception.appointments set source='whatsapp' where id=$1",[n1]); // staff changed it afterwards → kept
 await db.exec(f('supabase/rollbacks/20261202200000_masa_appointment_source.rollback.sql'));
 assert.equal(await src(a1),'unknown');assert.equal(await src(a2),'unknown');assert.equal(await src(n2),'unknown');assert.equal(await src(n1),'whatsapp');
 assert.equal(await src(a5),'facebook');
 assert.equal((await one("select source_kind from clinic_reception.masa_bookings where official_booking_id='B2'")).source_kind,'clinido');
 assert.equal((await one("select clinic_reception.masa_source_kind(11) k")).k,'clinido');
 await imp([{official_booking_id:'R1',booking_method_id:6}]);const r1=await appt();await link('R1',r1);assert.equal(await src(r1),'unknown','triggers gone');
 assert.equal((await one("select to_regprocedure('clinic_reception.masa_apply_source(uuid,boolean)') r")).r,null);
 // re-apply after rollback works
 await db.exec(M);assert.equal(await src(a1),'vezeeta');
 console.log('masa appointment source sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
