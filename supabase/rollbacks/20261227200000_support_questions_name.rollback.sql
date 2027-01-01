-- Rollback of 20261227200000_support_questions_name: the three functions say «كلود» again, letter by letter as before (checked by md5). Nothing else.
-- Run it before the rollback of 20261226130000 or 20261226120000.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_inbox_merge(jsonb)', 'ca1899658af9f65425fdf6fe1c56da63', '1d5d90e958edcfa4451cdd42539cd8dd',
      array['تذكير: الدعم الفني مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «أسئلة الدعم الفني»', 'الدعم الفني رد عليك تحت السؤال رقم '],
      array['تذكير: كلود مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «كلود بيسألك»', 'كلود رد عليك تحت السؤال رقم ']),
    ('modreq.plan(bigint,bigint,boolean,text,text)', '18d1efd8410b30ccbc5ef3ae5cb863aa', '534944ede846548e14430ae29774cd78',
      array['اكتب الدعم الفني هيعمل إيه'],
      array['اكتب كلود هيعمل إيه']),
    ('public.claude_decision_undo(uuid)', 'df57e55e024c9daad2c9ae8fb0ac904e', '21bb96df5db132f5dbca47c18a5a77ff',
      array['الدعم الفني بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'],
      array['كلود بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الملف مش مطبق، أو الدالة % اتغيّرت بعده (md5 %)', r.sig, h; end if;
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
-- <<< rollback <<<
commit;
