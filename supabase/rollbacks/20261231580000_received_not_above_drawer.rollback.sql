-- Rollback of 20261231580000_received_not_above_drawer: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.treasury_command_before_switch(text,jsonb,uuid)', $q$sh.end_counted = t.amount;
      if delta > 0 and not ending and cnt > clinic_finance.shift_available(t.from_shift) + t.amount then
        raise exception 'الرقم ده أكبر من كل الكاش اللي في الدرج اللي باعت — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$,
     $q$sh.end_counted = t.amount;
$q$),
    ('clinic_finance.peer_handover_before_switch(text,jsonb,uuid)', $q$using errcode = '42501', hint = 'not_yours'; end if;
        if not h.end_of_shift and cnt > h.amount and cnt > clinic_finance.shift_available(h.from_shift) + h.amount then
          raise exception 'الرقم ده أكبر من كل الكاش اللي في درج زميلك — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$,
     $q$using errcode = '42501', hint = 'not_yours'; end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
