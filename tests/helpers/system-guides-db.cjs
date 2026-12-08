// PGlite stand-in for the live server pieces «دليل النظام» relies on: auth.uid(), admins + admin_extra_roles, my_admin_id(),
// has_any_role() (same body as 20261108220000), storage.buckets / storage.objects with RLS. Used by the SQL test and the live-file test.
const {PGlite}=require('@electric-sql/pglite');
const uid=n=>'71000000-0000-4000-8000-'+String(n).padStart(12,'0'),aid=n=>'72000000-0000-4000-8000-'+String(n).padStart(12,'0');
const PEOPLE=[[1,'super_admin','سوبر'],[2,'general_manager','مدير'],[3,'reception','استقبال'],[4,'financial_manager','مالية'],[5,'page_manager','محتوى'],[6,'reception','استقبال 2']];
module.exports=async function(){const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;
  create schema auth;create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  grant usage on schema auth to authenticated,anon,service_role;grant execute on function auth.uid() to authenticated,anon,service_role;
  create table public.admins(id uuid primary key,user_id uuid,role text,active boolean default true,name text,created_at timestamptz default now());
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable security definer set search_path to 'public' as $$select id from public.admins where user_id=auth.uid() and active$$;
  create or replace function public.has_any_role(p_roles text[]) returns boolean language sql stable security definer set search_path to 'public' as $$
   select exists (select 1 from public.admins where user_id = auth.uid() and active and role = any(p_roles))
       or exists (select 1 from public.admin_extra_roles r join public.admins a on a.id = r.admin_id where a.user_id = auth.uid() and a.active and r.role = any(p_roles));$$;
  grant execute on function public.my_admin_id(),public.has_any_role(text[]) to authenticated,service_role;
  create schema storage;grant usage on schema storage to authenticated,service_role;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text);
  alter table storage.objects enable row level security;grant select on storage.objects to authenticated;`);
 for(const [n,role,name] of PEOPLE)await db.query('insert into public.admins(id,user_id,role,name) values($1,$2,$3,$4)',[aid(n),uid(n),role,name]);
 async function as(n){await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[n?uid(n):'']);await db.query("select set_config('request.jwt.claims',$1,false)",[n?JSON.stringify({sub:uid(n),role:'authenticated'}):'']);if(n)await db.exec('set role authenticated');}
 return {db,as,uid,aid,PEOPLE};};
