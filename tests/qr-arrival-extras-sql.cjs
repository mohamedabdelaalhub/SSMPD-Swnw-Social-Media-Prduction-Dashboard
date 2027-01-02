// ci:fast
// 20270104302000: a patient's own QR arrival (nobody signed in) puts the booking's other services on the visit; reception's arrival still uses the full command.
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS}=require('./helpers/desk-money-db.cjs'),N='qr_arrival_extras',OWNER=id(5);
(async()=>{const R='clinic_reception.',{rows,val,fns,file}=await make(`
 create sequence t_seq; create table t_me(id uuid); create function public.my_admin_id() returns uuid language sql stable as $$select id from t_me limit 1$$;
 alter table ${R}workspaces add column owner_id uuid; update ${R}workspaces set owner_id='${OWNER}';
 create table ${R}appointments(id uuid primary key,workspace_id uuid); create table ${R}visits(id uuid primary key,workspace_id uuid,appointment_id uuid,status text default 'open');
 create table ${R}orders(id uuid primary key default gen_random_uuid(),visit_id uuid,service_id uuid,quantity numeric,created_by uuid,how text,created_at timestamptz default now());
 create table ${R}appointment_extra_lines(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,service_id uuid,provider_id uuid,quantity numeric,added_order_id uuid,added_at timestamptz,add_error text,created_at timestamptz default timestamptz '2026-01-01'+nextval('t_seq')*interval '1 second');
 create table ${R}audit(workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
 create table ${R}services(id uuid primary key,workspace_id uuid,code text,version int default 1,active boolean default true,pricing_service_id uuid default gen_random_uuid(),placeholder boolean default false,price numeric default 200);
 insert into ${R}services(id,workspace_id,code) values('${id(71)}','${WS}','S71'),('${id(72)}','${WS}','S72'),('${id(99)}','${WS}','S99');
 -- the live price sync of one service: 72 was raised after the booking, so it gets a new version, once
 create table t_sync(s uuid);create function ${R}sync_catalog_for_command(ws uuid,a text,p jsonb) returns void language plpgsql as $$ begin insert into t_sync values((p->>'service_id')::uuid);
   if p->>'service_id'='${id(72)}' and not exists(select 1 from ${R}services where id='${id(73)}') then update ${R}services set active=false where id='${id(72)}';insert into ${R}services(id,workspace_id,code,version,price) values('${id(73)}','${WS}','S72',2,260); end if; end $$;
 create function ${R}lab_merge_later_on() returns boolean language sql as $$select false$$;
 -- stand-ins: the core operation (refuses a service nobody does), and the command that asks for a signed-in member
 create function ${R}service_operation(ws uuid,a text,p jsonb,me uuid) returns jsonb language plpgsql as $$ declare v uuid; begin if p->>'service_id'='${id(99)}' then raise exception 'راجع الخدمة وطبيبها'; end if;
   insert into ${R}orders(visit_id,service_id,quantity,created_by,how) values((p->>'visit_id')::uuid,(p->>'service_id')::uuid,(p->>'quantity')::numeric,me,coalesce(p->>'how','core')) returning id into v; return jsonb_build_object('id',v); end $$;
 create function public.clinic_reception_command(ws uuid,a text,p jsonb,t uuid) returns jsonb language plpgsql as $$ begin if public.my_admin_id() is null then raise exception 'غير مسموح'; end if; return ${R}service_operation(ws,a,p||'{"how":"command"}',public.my_admin_id()); end $$;
 set check_function_bodies=off; ${def(R+'appointment_extra_lines_apply',R+'visit_opened_extras')}
 create constraint trigger trg_visit_opened_extras after insert on ${R}visits deferrable initially deferred for each row execute function ${R}visit_opened_extras();`);
 let n=100;const arrive=async(who,...svc)=>{const a=id(++n),v=id(++n);await file(`delete from t_me;${who?`insert into t_me values('${who}');`:''}insert into ${R}appointments values('${a}','${WS}')`);
  for(const s of svc)await file(`insert into ${R}appointment_extra_lines(workspace_id,appointment_id,service_id,quantity) values('${WS}','${a}','${id(s)}',2)`);await file(`insert into ${R}visits(id,workspace_id,appointment_id) values('${v}','${WS}','${a}')`);
  return {o:(await rows(`select how,created_by c,quantity::int q from ${R}orders where visit_id=$1 order by created_at,id`,[v])).map(r=>[r.how,r.c,r.q]),e:(await rows(`select added_order_id is not null a,add_error e from ${R}appointment_extra_lines where appointment_id=$1 order by created_at`,[a])).map(r=>[r.a,r.e])};};
 assert.deepEqual(await arrive(null,71),{o:[],e:[[false,null]]},'the fault: nothing added, and not even a reason');const f0=await fns();
 await file(mig(N));await assert.rejects(()=>file(mig(N)));
 assert.deepEqual(await arrive(null,71,72),{o:[['core',OWNER,2],['core',OWNER,2]],e:[[true,null],[true,null]]});
 assert.deepEqual((await rows('select count(*)::int n from t_sync'))[0].n,2,'the price of each is synced first');assert.equal(await val(`select count(*)::int from ${R}orders where service_id='${id(73)}'`),1,'the live version of the service, not the one of the booking');
 assert.deepEqual(await arrive(null,99,71),{o:[['core',OWNER,2]],e:[[false,'راجع الخدمة وطبيبها'],[true,null]]},'a refused one keeps its reason and stops nobody');
 assert.deepEqual(await arrive(id(8),71),{o:[['command',id(8),2]],e:[[true,null]]},'reception: the full command, in her name');
 assert.deepEqual(await arrive(null),{o:[],e:[]});
 await file(rollback(N));assert.deepEqual(await fns(),f0,'the exact old text');console.log('PASS the QR arrival brings every service of the booking');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
