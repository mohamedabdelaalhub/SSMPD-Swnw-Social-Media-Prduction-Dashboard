// PGlite with only the tables a desk-money fix of 2026-12-31 reads (invented rows) and the UNTOUCHED function bodies of the server
// (desk-money-live-defs.json, letter for letter), so each migration meets the exact text it patches.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path');
const DEFS=require('./desk-money-live-defs.json'),root=path.resolve(__dirname,'../..');
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=id(1);
const find=(dir,n,end)=>fs.readFileSync(path.join(root,dir,fs.readdirSync(path.join(root,dir)).find(f=>f.endsWith('_'+n+end))),'utf8');
// the md5 pins of a file are for the server's own texts (checked word for word by the live tests and tests/desk-fix-files.cjs); a setting built here from older files leaves them out
const unpin=s=>s.replace(/  for x in select \* from \(values\n    \('[^']+', array\[[\s\S]*?\n  end loop;\n/,'');
// a setting built from older files holds the same line in another layer of the same command: the edit goes to the layer that has it
async function place(rows,sql){for(const [,f,was,,now] of [...sql.matchAll(/\('([a-z_.]+\([a-z,\[\]]*\))', (\$q\$([\s\S]*?)\$q\$),\s+\$q\$([\s\S]*?)\$q\$\)/g)].map(m=>[m[0],m[1],m[3],0,m[4]])){
 const r=(await rows("select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','ro_inner') and p.prokind='f' and position($1 in p.prosrc)>0",[was])).map(x=>x.f);
 if(r.length===1&&r[0]!==f&&'public.'+r[0]!==f)sql=sql.split("('"+f+"',").join("('"+(r[0].includes('.')?r[0]:'public.'+r[0])+"',");}return sql;}
const on=(f,v=true)=>`create or replace function clinic_reception.${f}() returns boolean language sql stable set search_path = pg_catalog as $$ select ${v} $$;`;
const mig=n=>unpin(find('supabase/migrations',n,'.sql')),rollback=n=>unpin(find('supabase/rollbacks',n,'.rollback.sql'));
const def=(...n)=>n.map(k=>{const f=Object.keys(DEFS).find(x=>x.split('(')[0]===k);if(!f)throw Error('no saved body for '+k);return DEFS[f].trimEnd()+';';}).join('\n');
const BASE=`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
 create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;
 create table clinic_reception.workspaces(id uuid primary key,mode text); insert into clinic_reception.workspaces values('${WS}','live');`;
async function make(sql){const db=await PGlite.create();await db.exec(BASE+sql);
 const rows=async(s,a)=>(await db.query(s,a)).rows,val=async(s,a)=>{const r=(await rows(s,a))[0];return r&&Object.values(r)[0];};
 const fns=()=>rows("select p.oid::regprocedure::text f,pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance','ro_inner') and p.prokind='f' order by 1");
 const file=async s=>{try{await db.exec(s);}catch(e){await db.exec('rollback');throw e;}};
 return {db,rows,val,fns,file};}
module.exports={place,unpin,on,make,def,mig,rollback,id,WS};
