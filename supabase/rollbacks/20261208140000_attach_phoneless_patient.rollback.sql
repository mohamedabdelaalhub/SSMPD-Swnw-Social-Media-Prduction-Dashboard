-- Rollback of 20261208140000_attach_phoneless_patient.sql: the previous clinic_reception_command. Reception copies already attached
-- with a typed mobile stay (they are ordinary workspace patients); the archive files were never touched.
begin;
-- the inner function takes back exactly the wrapper's privileges
do $$ declare x record; begin
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function clinic_reception.command_before_attach_phone(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
end $$;
drop function if exists public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_attach_phone(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_attach_phone(uuid, text, jsonb, uuid) rename to clinic_reception_command;
commit;
