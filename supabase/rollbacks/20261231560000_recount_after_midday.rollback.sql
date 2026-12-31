-- Rollback of 20261231560000_recount_after_midday: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)', $q$where from_shift=s.id and status='approved' and created_at>=s.ended_at) then raise exception 'إعادة الجرد$q$,
     $q$where from_shift=s.id and status='approved') then raise exception 'إعادة الجرد$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
