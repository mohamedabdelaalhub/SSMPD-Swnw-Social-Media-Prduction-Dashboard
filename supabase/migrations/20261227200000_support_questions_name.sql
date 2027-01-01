-- What people read as «كلود» in the questions becomes «الدعم الفني» (owner 2026-12-27 «عايز بدل اسم أسئلة كلود، خليها أسئلة الدعم الفني»).
--   * Words only, in three functions: the bell's lines (modreq.ask_inbox_merge), one refusal of modreq.plan and one of public.claude_decision_undo. Names, keys, rights and what they do stay.
--   * Each function is taken as it is now and only the sentences below are replaced; a body whose md5 is not the expected one (last written in 20261226130000 and 20261226120000) stops the file.
-- After 20261226130000.  Rollback: supabase/rollbacks/20261227200000_support_questions_name.rollback.sql · Live dry-run: tests/support-questions-name-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_inbox_merge(jsonb)', '1d5d90e958edcfa4451cdd42539cd8dd', 'ca1899658af9f65425fdf6fe1c56da63',
      array['تذكير: كلود مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «كلود بيسألك»', 'كلود رد عليك تحت السؤال رقم '],
      array['تذكير: الدعم الفني مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «أسئلة الدعم الفني»', 'الدعم الفني رد عليك تحت السؤال رقم ']),
    ('modreq.plan(bigint,bigint,boolean,text,text)', '534944ede846548e14430ae29774cd78', '18d1efd8410b30ccbc5ef3ae5cb863aa',
      array['اكتب كلود هيعمل إيه'],
      array['اكتب الدعم الفني هيعمل إيه']),
    ('public.claude_decision_undo(uuid)', '21bb96df5db132f5dbca47c18a5a77ff', 'df57e55e024c9daad2c9ae8fb0ac904e',
      array['كلود بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'],
      array['الدعم الفني بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h = r.became then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if h is distinct from r.was then raise exception 'الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجملة رقم % في % مش موجودة مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    execute d;
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.sig::regprocedure) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.sig; end if;
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
commit;
