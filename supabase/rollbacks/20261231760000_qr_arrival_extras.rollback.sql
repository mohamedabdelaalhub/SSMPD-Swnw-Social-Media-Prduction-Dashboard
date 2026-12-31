-- Rollback of 20261231760000_qr_arrival_extras: a QR arrival adds the first service only again. Services already added stay on their visits.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^clinic_reception\.appointment_extra_lines_apply$',
       $a$      res := public.clinic_reception_command(ws, 'order_add',
               jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity,
                                  'confirm_duplicate', true), gen_random_uuid());$a$,
       $b$      if public.my_admin_id() is null then   -- the patient's own QR arrival: nobody is signed in (20261231760000)
        res := clinic_reception.service_operation(ws, 'order_add', jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity),
                 (select w.owner_id from clinic_reception.workspaces w where w.id = ws));
      else
        res := public.clinic_reception_command(ws, 'order_add',
               jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity,
                                  'confirm_duplicate', true), gen_random_uuid());
      end if;$b$),
      (2, '^clinic_reception\.visit_opened_extras$',
       $a$me uuid := public.my_admin_id();$a$,
       $b$me uuid := coalesce(public.my_admin_id(), (select w.owner_id from clinic_reception.workspaces w where w.id = new.workspace_id));$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
