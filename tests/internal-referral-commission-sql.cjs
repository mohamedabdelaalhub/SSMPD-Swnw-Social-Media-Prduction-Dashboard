// ci:fast
// 20261202240000 «التحويل داخل المركز» 10% «من الصافي بعد الخامات والمنصة»: commission = (net − platform − materials) × 10%, final in the
// service_operation fee line (referral_cut_final), deducted once from the performer's fee. Execute fills order_ext.referring_doctor_key from the
// booking's internal referrer (before the unchanged execute), never over a hand-typed «الطبيب المُحيل», never for self-referral, never
// twice; execute_many too; rollback restores the command and undoes fills on orders not executed yet.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const WS='11111111-1111-1111-1111-111111111111',ME='00000000-0000-0000-0000-0000000000a1';
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;
  create function public.my_admin_id() returns uuid language sql stable as $$select '${ME}'::uuid$$;
  create table clinic_reception.auto_time_saved_defs(name text primary key,def text not null);
  insert into clinic_reception.auto_time_saved_defs values('command_source_before_doctor_referral','-- 20261202220000');
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),doctor_key text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),referrer_kind text,referrer_provider_id uuid,created_by uuid,source text);
  create schema clinic_finance;create table clinic_finance.month_end_parties(key text primary key,percent numeric);insert into clinic_finance.month_end_parties values('vezeeta',25);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,provider_id uuid,quantity numeric default 1,price numeric,discount numeric default 0,status text default 'ordered',doctor_fee numeric,material numeric default 0,platform_pct numeric default 0);
  create table clinic_reception.order_ext(order_id uuid primary key,kind text not null,mode text not null default 'internal',billing_party text not null default 'center',referring_doctor_key text,performing_doctor_key text,priced jsonb);
  create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  -- referral_try / referral_cut with the platform exception exactly as 20261126200000 wrote it
  create function clinic_reception.referral_try(p_order uuid) returns text language plpgsql as $$declare o clinic_reception.orders%rowtype;begin
   select * into o from clinic_reception.orders where id=p_order;
    if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments ap on ap.id = v.appointment_id
               join clinic_finance.month_end_parties q on q.key = ap.source and q.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and q.percent is not null
               where v.id = o.visit_id) then return 'platform'; end if;  -- مريض جه من منصة: مفيش نسبة إحالة (المالك)
   return 'posted';end$$;
  create function clinic_reception.referral_cut(p_order uuid) returns numeric language plpgsql as $$declare o clinic_reception.orders%rowtype;ref text;perf text;amt numeric;begin
   select * into o from clinic_reception.orders where id=p_order;select nullif(trim(referring_doctor_key),''),nullif(trim(performing_doctor_key),''),round(coalesce((priced->>'referral_commission')::numeric,0),2) into ref,perf,amt from clinic_reception.order_ext where order_id=p_order;
   if ref is null or coalesce(amt,0)<=0 then return 0;end if;if ref=perf or ref=(select doctor_key from clinic_reception.providers where id=o.provider_id) then return 0;end if;
  if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments ap on ap.id = v.appointment_id
             join clinic_finance.month_end_parties q on q.key = ap.source and q.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and q.percent is not null
             where v.id = o.visit_id) then return 0; end if;
   return amt;end$$;
  create function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql as $$select round(p_net*coalesce(platform_pct,0)/100,2) from clinic_reception.orders where id=p_order$$;
  -- service_operation 'execute' with the live fee line shape (20261126200000): materials consumed at execution = included_cost
  create function clinic_reception.service_operation(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$
  declare o clinic_reception.orders%rowtype;net numeric;included_cost numeric;fee numeric;begin
   select * into o from clinic_reception.orders where id=(p_payload->>'id')::uuid;
   net:=round(o.price*(1-o.discount/100.0),2);included_cost:=coalesce(o.material,0);
   fee:=round(greatest(0,net-clinic_reception.platform_cut(o.id,net)-clinic_reception.referral_cut(o.id)-included_cost)*60/100,2);
   update clinic_reception.orders set status='completed',doctor_fee=fee where id=o.id;return jsonb_build_object('fee',fee);end$f$;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$
  declare it jsonb;begin
   if p_action in ('execute','execute_many') then for it in select x from jsonb_array_elements(case when p_action='execute' then jsonb_build_array(p_payload) else p_payload->'orders' end) x loop
     perform clinic_reception.service_operation(p_workspace,'execute',it,p_token);end loop;end if;
   return jsonb_build_object('ok',p_action);end$f$;
  grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
 const M=fs.readFileSync('supabase/migrations/20261202240000_internal_referral_commission.sql','utf8');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const prov=async k=>(await one('insert into clinic_reception.providers(doctor_key) values($1) returning id',[k])).id;
 const NEURO=await prov('EMP-NEURO'),PHYSIO=await prov('EMP-PHYSIO'),NOKEY=await prov(null);
 const mk=async(refKind,refProv,performer,price=1000,discount=0,material=0,platform=0,source=null)=>{const a=(await one('insert into clinic_reception.appointments(referrer_kind,referrer_provider_id,created_by,source) values($1,$2,$3,$4) returning id',[refKind,refProv,ME,source])).id;
   const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[a])).id;
   return (await one('insert into clinic_reception.orders(workspace_id,visit_id,provider_id,price,discount,material,platform_pct) values($1,$2,$3,$4,$5,$6,$7) returning id',[WS,v,performer,price,discount,material,platform])).id;};
 const exec=id=>q("select public.clinic_reception_command($1,'execute',$2::jsonb,gen_random_uuid())",[WS,JSON.stringify({id})]);
 const ext=async id=>(await one('select * from clinic_reception.order_ext where order_id=$1',[id]));
 const fee=async id=>+(await one('select doctor_fee f from clinic_reception.orders where id=$1',[id])).f;
 // 1) مخ وأعصاب → علاج طبيعي: 10% of net to the neurologist, off the physio's fee first
 const o1=await mk('internal',NEURO,PHYSIO,1000);await exec(o1);
 let e=await ext(o1);assert.equal(e.referring_doctor_key,'EMP-NEURO');assert.equal(+e.priced.referral_commission,100);assert.equal(+e.priced.referral_rate,10);assert.equal(e.priced.referral_auto,true);
 assert.equal(await fee(o1),540,'performer: (1000 − 100) × 60%');
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='referral_auto'")).n,1);
 // base = net after the patient discount
 const o2=await mk('internal',NEURO,PHYSIO,1000,20);await exec(o2);assert.equal(+(await ext(o2)).priced.referral_commission,80,'(1000 − 20%) × 10%');
 // «من الصافي بعد الخامات والمنصة»: 1000, materials 200 → base 800 → 80; performer (1000 − 80 − 200) × 60% = 432
 const o2b=await mk('internal',NEURO,PHYSIO,1000,0,200);await exec(o2b);e=await ext(o2b);
 assert.equal(+e.priced.referral_base,800);assert.equal(+e.priced.referral_commission,80);assert.equal(+e.priced.material,200);assert.equal(+e.priced.platform,0);
 assert.equal(await fee(o2b),432,'commission deducted once');
 // the platform's own كشف (platform_cut > 0): the platform takes its share, no internal referral on it
 const pk=await mk('internal',NEURO,PHYSIO,600,0,0,25,'vezeeta');await exec(pk);assert.equal(await ext(pk),undefined,'platform kashf: no auto referral');assert.equal(await fee(pk),270,'(600 − 150) × 60%');
 // R6: the visit came from vezeeta, the referred service has no platform share → A gets 10%, deducted AND posted
 const r6=await mk('internal',NEURO,PHYSIO,600,0,0,0,'vezeeta');await exec(r6);e=await ext(r6);
 assert.equal(+e.priced.referral_commission,60);assert.equal(await fee(r6),324,'(600 − 60) × 60%');
 assert.equal((await one('select clinic_reception.referral_try($1) r',[r6])).r,'posted','auto referral posted on a platform visit');
 // a hand-typed referral on a platform visit keeps today's rule (nothing)
 const r7=await mk(null,null,PHYSIO,600,0,0,0,'vezeeta');await q("insert into clinic_reception.order_ext(order_id,kind,referring_doctor_key,priced) values($1,'service','EMP-OTHER','{\"referral_commission\":60}')",[r7]);
 await exec(r7);assert.equal(await fee(r7),360,'manual on platform visit: not deducted');assert.equal((await one('select clinic_reception.referral_try($1) r',[r7])).r,'platform');
 // materials above the net: no negative commission
 const o2c=await mk('internal',NEURO,PHYSIO,100,0,150);await exec(o2c);assert.equal(+(await ext(o2c)).priced.referral_commission,0);
 // 2) a hand-typed «الطبيب المُحيل» wins (nothing counted twice)
 const o3=await mk('internal',NEURO,PHYSIO,1000);await q("insert into clinic_reception.order_ext(order_id,kind,referring_doctor_key,priced) values($1,'service','EMP-OTHER','{\"referral_commission\":50}')",[o3]);
 await exec(o3);e=await ext(o3);assert.equal(e.referring_doctor_key,'EMP-OTHER');assert.equal(+e.priced.referral_commission,50);assert.equal(await fee(o3),570,'manual not recomputed');
 // an existing order_ext row without a referral (e.g. lab details) is completed, other keys kept
 const o4=await mk('internal',NEURO,PHYSIO,500);await q("insert into clinic_reception.order_ext(order_id,kind,priced) values($1,'lab','{\"provider_payable\":120}')",[o4]);
 await exec(o4);e=await ext(o4);assert.equal(e.kind,'lab');assert.equal(e.referring_doctor_key,'EMP-NEURO');assert.equal(+e.priced.provider_payable,120);assert.equal(+e.priced.referral_commission,50);
 // 3) no commission: self-referral, external referrer, no referrer, referrer without a key, already executed
 const o5=await mk('internal',PHYSIO,PHYSIO);await exec(o5);assert.equal(await ext(o5),undefined,'self-referral');assert.equal(await fee(o5),600);
 const o6=await mk('external',null,PHYSIO);await exec(o6);assert.equal(await ext(o6),undefined,'outside doctor: recorded only');
 const o7=await mk(null,null,PHYSIO);await exec(o7);assert.equal(await ext(o7),undefined);
 const o8=await mk('internal',NOKEY,PHYSIO);await exec(o8);assert.equal(await ext(o8),undefined,'no doctor key');
 assert.equal((await one("select clinic_reception.auto_referral($1) r",[o1])).r,'skip','executed orders untouched');
 // 4) execute_many
 const a1=await mk('internal',NEURO,PHYSIO,300),a2=await mk('internal',NEURO,PHYSIO,700);
 await q("select public.clinic_reception_command($1,'execute_many',$2::jsonb,gen_random_uuid())",[WS,JSON.stringify({orders:[{id:a1},{id:a2}]})]);
 assert.equal(+(await ext(a1)).priced.referral_commission,30);assert.equal(+(await ext(a2)).priced.referral_commission,70);
 // other actions pass through untouched
 assert.deepEqual((await one("select public.clinic_reception_command($1,'book','{}'::jsonb,gen_random_uuid()) r",[WS])).r,{ok:'book'});
 // 5) rollback: fills on NOT executed orders undone, executed kept
 const p1=await mk('internal',NEURO,PHYSIO,1000);await q('select clinic_reception.auto_referral($1)',[p1]);
 const p2=await mk('internal',NEURO,PHYSIO,1000);await q("insert into clinic_reception.order_ext(order_id,kind,priced) values($1,'lab','{\"provider_payable\":9}')",[p2]);await q('select clinic_reception.auto_referral($1)',[p2]);
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202240000_internal_referral_commission.rollback.sql','utf8'));
 assert.equal(await ext(p1),undefined,'created row removed');e=await ext(p2);assert.equal(e.referring_doctor_key,null);assert.equal(+e.priced.referral_commission,0);assert.equal(+e.priced.provider_payable,9);
 assert.equal(+(await ext(o1)).priced.referral_commission,100,'executed order kept');
 assert.doesNotMatch((await one("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).d,/referral_cut_final/,'fee line restored');
 assert.equal((await one('select clinic_reception.referral_try($1) r',[r6])).r,'platform','referral_try restored');
 assert.doesNotMatch((await one("select pg_get_functiondef('clinic_reception.referral_cut(uuid)'::regprocedure) d")).d,/referral_is_auto/,'referral_cut restored');
 assert.equal((await one("select to_regprocedure('clinic_reception.referral_cut_final(uuid,numeric,numeric)') r")).r,null);
 const r1=await mk('internal',NEURO,PHYSIO,1000);await exec(r1);assert.equal(await ext(r1),undefined,'no auto fill after rollback');
 await db.exec(M);const r2=await mk('internal',NEURO,PHYSIO,1000);await exec(r2);assert.equal(+(await ext(r2)).priced.referral_commission,100,'re-apply works');
 console.log('internal referral commission sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
