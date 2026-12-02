// ci:fast
// 20261201250000: masa_import stores Masa's booking method (optional keys, fixed mapping), the read RPC groups by source,
// and an import without the new keys behaves exactly as before. The previous fallback_api is a stub that upserts masa_bookings.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;
  create table clinic_reception.providers(id uuid primary key,name text);
  create table clinic_reception.masa_bookings(official_booking_id text primary key,workspace_id uuid,provider_id uuid,starts_at timestamptz,status text default 'active',patient_name text);
  create table clinic_reception.external_bookings(id serial,source text,external_id text,appointment_id uuid,day date);
  create table t_calls(op text,payload jsonb);
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin
    if current_setting('t.deny',true)='1' then raise exception 'ليس لديك صلاحية';end if;return gen_random_uuid();end$$;
  create function public.clinic_reception_fallback_api(p_op text,p_payload jsonb) returns jsonb language plpgsql security definer as $$
  declare it jsonb;begin insert into t_calls values(p_op,p_payload);
    if p_op='masa_import' then for it in select value from jsonb_array_elements(p_payload->'items') loop
      insert into clinic_reception.masa_bookings(official_booking_id,workspace_id,provider_id,starts_at,patient_name)
        values(it->>'official_booking_id','11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222',(it->>'starts_at')::timestamptz,it->>'patient_name')
        on conflict(official_booking_id) do update set patient_name=excluded.patient_name;end loop;
      return jsonb_build_object('ok',true,'imported',jsonb_array_length(p_payload->'items'));end if;
    return jsonb_build_object('ok',true,'op',p_op);end$$;
  grant execute on function public.clinic_reception_fallback_api(text,jsonb) to service_role;
  insert into clinic_reception.providers values('22222222-2222-2222-2222-222222222222','د. تجربة');`);
  const f=n=>fs.readFileSync(n,'utf8'),M=f('supabase/migrations/20261201250000_masa_booking_source.sql');
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const ws='11111111-1111-1111-1111-111111111111',day='2026-12-02',at=day+'T10:00:00+02:00';
  const imp=items=>one("select public.clinic_reception_fallback_api('masa_import',$1::jsonb) r",[JSON.stringify({items})]);
  const row=id=>one("select * from clinic_reception.masa_bookings where official_booking_id=$1",[id]);
  // 1) without the new keys: same result as the previous function, nothing stored
  let r=(await imp([{official_booking_id:'M0',starts_at:at,patient_name:'ا'}])).r;assert.deepEqual(r,{ok:true,imported:1});
  let m=await row('M0');assert.equal(m.booking_method_id,null);assert.equal(m.booking_method,null);assert.equal(m.source_kind,null);
  // 2) id 6 → vezeeta (server mapping wins over a wrong agent kind); id 20 → doctor name, no kind; 99 → unknown; id 3 → referral
  await imp([{official_booking_id:'M1',starts_at:at,patient_name:'ب',booking_method_id:6,booking_method:'Vezeeta',source_kind:'facebook'},
             {official_booking_id:'M2',starts_at:at,patient_name:'ج',booking_method_id:20,booking_method:'  د. سامي  '},
             {official_booking_id:'M3',starts_at:at,patient_name:'د',booking_method_id:99,booking_method:'X'},
             {official_booking_id:'M4',starts_at:at,patient_name:'ه',booking_method_id:'3',booking_method:'تحويلات اطباء'},
             {official_booking_id:'M5',starts_at:at,patient_name:'و',source_kind:'whatsapp'},
             {official_booking_id:'M6',starts_at:at,patient_name:'ز',booking_method_id:'abc',booking_method:'x'.repeat(90),source_kind:'evil'}]);
  m=await row('M1');assert.equal(m.booking_method_id,6);assert.equal(m.booking_method,'Vezeeta');assert.equal(m.source_kind,'vezeeta');
  m=await row('M2');assert.equal(m.booking_method_id,20);assert.equal(m.booking_method,'د. سامي');assert.equal(m.source_kind,null);
  m=await row('M3');assert.equal(m.source_kind,null);m=await row('M4');assert.equal(m.source_kind,'doctor_referral');
  m=await row('M5');assert.equal(m.booking_method_id,null);assert.equal(m.source_kind,'whatsapp','kind alone is used when no id');
  m=await row('M6');assert.equal(m.booking_method_id,null);assert.equal(m.booking_method.length,60);assert.equal(m.source_kind,null,'unknown kind refused');
  // 3) a later item without the keys keeps what was stored
  await imp([{official_booking_id:'M1',starts_at:at,patient_name:'ب2'}]);m=await row('M1');assert.equal(m.patient_name,'ب2');assert.equal(m.source_kind,'vezeeta');
  // other ops pass through
  assert.deepEqual((await one("select public.clinic_reception_fallback_api('health','{}') r")).r,{ok:true,op:'health'});
  // 4) report + tags
  await q("insert into clinic_reception.external_bookings(source,external_id,appointment_id,day) values('masa','M1','33333333-3333-3333-3333-333333333333',$1),('masa','M2','44444444-4444-4444-4444-444444444444',$1),('masa','M0','55555555-5555-5555-5555-555555555555',$1),('whatsapp','M3','66666666-6666-6666-6666-666666666666',$1)",[day]);
  const rep=(await one("select public.clinic_reception_masa_sources($1,'report',$2::jsonb) r",[ws,JSON.stringify({from:day,to:day})])).r;
  assert.equal(rep.total,7);const g=Object.fromEntries(rep.groups.map(x=>[x.kind,x]));
  assert.equal(g.vezeeta.count,1);assert.equal(g.doctor_referral.count,2);assert.equal(g.unknown.count,3);assert.equal(g.whatsapp.count,1);
  assert.deepEqual(g.doctor_referral.doctors.map(d=>[d.name,d.count]).sort(),[['',1],['د. سامي',1]]);assert.equal(g.vezeeta.doctors,null);
  assert.equal(rep.rows.length,7);assert.equal(rep.rows[0].doctor_name,'د. تجربة');
  const tags=(await one("select public.clinic_reception_masa_sources($1,'tags',$2::jsonb) r",[ws,JSON.stringify({from:day,to:day})])).r.tags;
  assert.deepEqual(tags.map(t=>[t.appointment_id.slice(0,2),t.kind,t.method]).sort(),[['33','vezeeta','Vezeeta'],['44','doctor_referral','د. سامي']],'no tag without a method; whatsapp row ignored');
  await q("update clinic_reception.masa_bookings set status='cancelled' where official_booking_id='M3'");
  assert.equal((await one("select public.clinic_reception_masa_sources($1,'report',$2::jsonb) r",[ws,JSON.stringify({from:day,to:day})])).r.total,6,'cancelled not counted');
  await db.exec("set t.deny='1'");await assert.rejects(()=>q("select public.clinic_reception_masa_sources($1,'report','{}')",[ws]),/صلاحية/);await db.exec("reset t.deny");
  await assert.rejects(()=>q("select public.clinic_reception_masa_sources($1,'report',$2::jsonb)",[ws,'{"from":"2026-01-01","to":"2026-06-01"}']),/٦٢/);
  await assert.rejects(()=>q("select public.clinic_reception_masa_sources($1,'x','{}')",[ws]),/غير معروف/);
  const priv=(fn,role)=>one(`select has_function_privilege('${role}','${fn}','execute') x`).then(x=>x.x);
  assert.equal(await priv('public.clinic_reception_masa_sources(uuid,text,jsonb)','authenticated'),true);
  assert.equal(await priv('public.clinic_reception_masa_sources(uuid,text,jsonb)','anon'),false);
  assert.equal(await priv('public.clinic_reception_fallback_api(text,jsonb)','service_role'),true);
  assert.equal(await priv('public.clinic_reception_fallback_api(text,jsonb)','authenticated'),false);
  assert.equal(await priv('clinic_reception.fallback_api_before_source(text,jsonb)','authenticated'),false);
  await db.exec(f('supabase/rollbacks/20261201250000_masa_booking_source.rollback.sql'));
  assert.equal((await one("select to_regprocedure('public.clinic_reception_masa_sources(uuid,text,jsonb)') x")).x,null);
  r=(await imp([{official_booking_id:'M9',starts_at:at,patient_name:'ح',booking_method_id:1}])).r;assert.deepEqual(r,{ok:true,imported:1});
  assert.equal((await row('M9')).source_kind,null,'rolled back: nothing stored');
  assert.equal(await priv('public.clinic_reception_fallback_api(text,jsonb)','service_role'),true);
  console.log('masa booking source sql: ok');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
