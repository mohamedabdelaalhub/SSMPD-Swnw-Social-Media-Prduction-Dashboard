// PGlite with the smallest tables the second round of check fixes touches (invented rows) and the UNTOUCHED function bodies of the server
// (round-two-live-defs.json, letter for letter), so each migration meets the exact text it patches.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path');
const DEFS=require('./round-two-live-defs.json'),root=path.resolve(__dirname,'../..');
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=id(1);
const find=(dir,n,end)=>fs.readFileSync(path.join(root,dir,fs.readdirSync(path.join(root,dir)).find(f=>f.endsWith('_'+n+end))),'utf8');
const mig=n=>find('supabase/migrations',n,'.sql'),rollback=n=>find('supabase/rollbacks',n,'.rollback.sql');
const def=(...n)=>n.map(k=>{const f=Object.keys(DEFS).find(x=>x.split('(')[0]===k);if(!f)throw Error('no saved body for '+k);return DEFS[f].trimEnd()+';';}).join('\n');
const BASE=`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
 create table public.admins(id uuid primary key,name text,email text,role text);
 create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
 create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;`;
async function make(sql){const db=await PGlite.create();await db.exec(BASE+sql);
 const rows=async(s,a)=>(await db.query(s,a)).rows,val=async(s,a)=>{const r=(await rows(s,a))[0];return r&&Object.values(r)[0];},as=who=>db.query("select set_config('t.me',$1,false)",[who||'']);
 const fns=()=>rows("select p.oid::regprocedure::text f,pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance') and p.prokind='f' order by 1");
 const file=async s=>{try{await db.exec(s);}catch(e){await db.exec('rollback');throw e;}};
 return {db,rows,val,as,fns,file};}
module.exports={make,def,mig,rollback,id,WS};
