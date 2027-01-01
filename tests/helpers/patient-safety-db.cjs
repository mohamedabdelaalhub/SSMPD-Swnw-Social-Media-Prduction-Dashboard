// PGlite with the smallest reception / archive tables the patient-safety fixes of 2026-12-31 touch (invented rows) and the UNTOUCHED function
// bodies of the server (patient-safety-live-defs.json, letter for letter, so each migration's md5 check runs for real).
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path');
const DEFS=require('./patient-safety-live-defs.json'),root=path.resolve(__dirname,'../..'),read=f=>fs.readFileSync(path.join(root,f),'utf8');
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=id(1);
const N1=id(11),N2=id(12);
const BASE=`create role authenticated; create role anon; create role service_role; create schema clinic_reception;
 create table public.admins(id uuid primary key,name text,email text,role text);
 create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
 create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;
 create function public.require_staff_caller() returns void language plpgsql as $$begin if public.my_admin_id() is null then raise exception 'staff only' using errcode='42501'; end if; end$$;
 create table clinic_reception.workspaces(id uuid primary key,mode text,active boolean default true);
 create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,name text,file_no text,phone text);
 create table clinic_reception.appointments(id uuid primary key,workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz default now(),status text default 'booked');
 insert into clinic_reception.workspaces values('${WS}','live',true);
 insert into public.admins values('${N1}','ممرضة أ','n1@test','nursing'),('${N2}','ممرضة ب','n2@test','nursing');`;
const def=(...n)=>n.map(k=>{const f=Object.keys(DEFS).find(x=>x.split('(')[0].split('.')[1]===k);if(!f)throw Error(k);return DEFS[f].trimEnd()+';';}).join('\n');
const mig=n=>read('supabase/migrations/'+fs.readdirSync(path.join(root,'supabase/migrations')).find(f=>f.endsWith('_'+n+'.sql')));
const rollback=n=>read('supabase/rollbacks/'+fs.readdirSync(path.join(root,'supabase/rollbacks')).find(f=>f.endsWith('_'+n+'.rollback.sql')));
async function make(sql){const db=await PGlite.create();await db.exec(BASE+(sql||''));
 const as=who=>db.query("select set_config('t.me',$1,false)",[who||'']),val=async(s,a)=>{const r=(await db.query(s,a)).rows[0];return r&&Object.values(r)[0];};
 const body=async f=>val('select pg_get_functiondef($1::regprocedure) d',[f]);return {db,as,val,body};}
module.exports={make,def,mig,rollback,id,WS,N1,N2};
