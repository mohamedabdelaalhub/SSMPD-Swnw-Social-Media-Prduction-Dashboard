-- Rollback of 20261220040000_inbox_audience_6.sql — exact: the previous inbox body gets its public name and grants back, the inserted block
-- leaves the base (the base text becomes byte for byte what it was), the helper goes. Read-only; no data.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_aud6() set schema public;
alter function public.review_inbox_before_aud6() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $unpatch$
declare d text := pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure);
  a text := 'if not (fin_view or fin_review or desk or rx) then';
  b text := E'if not (fin_view or fin_review or desk or rx) and clinic_finance.inbox_narrow_member() then -- inbox_audience_6\n'
         || E'    return jsonb_build_object(''visible'', true, ''narrow'', true, ''requests'', ''[]''::jsonb, ''shifts'', ''[]''::jsonb, ''handovers'', ''[]''::jsonb,\n'
         || E'                              ''open_shifts'', ''[]''::jsonb, ''counts'', jsonb_build_object(''requests'', 0, ''total'', 0));\n'
         || E'  end if; -- inbox_audience_6 end\n  ';
begin
  if position(b || a in d) = 0 then raise exception 'الأساس مش فيه الإضافة'; end if;
  execute replace(d, b || a, a);
end $unpatch$;
drop function clinic_finance.inbox_narrow_member();
-- <<< rollback <<<
commit;
