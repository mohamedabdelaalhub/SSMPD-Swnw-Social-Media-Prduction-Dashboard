-- Rollback of 20261229830000_request_comment_files: every function letter by letter as before (checked by md5) and the new ones go. No comment and no file is lost: a file that came with a comment
-- is then listed with the files of its request, and applying again does not bring it back under the comment.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regprocedure('modreq.reads_request(uuid)') is null then raise exception 'الملف مش مطبق'; end if; end $$;
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.talk(uuid,uuid,uuid)', '67808d8c8038241ba8c9da3913d97249', '6430eb0a6c4a91bf49de62795967d213',
      array[$t$'text', m.body, 'files', (select jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id) from modreq.files f where f.message_id = m.id), 'by'$t$],
      array[$t$'text', m.body, 'by'$t$]),
    ('modreq.shared_items(uuid)', '9c607bcea95f2913a431fa6e202e89c2', '77f915a2a3fe46e3d217854862787194',
      array[$t$from modreq.files f where f.request_id = r.id and f.message_id is null)$t$],
      array[$t$from modreq.files f where f.request_id = r.id)$t$]),
    ('public.modification_request_files(boolean)', '4567f1a0a4dc2ad3528f1e7dab6c5c47', '46e0a4b6a07ac400d487fd3a59f58b50',
      array[$t$from (select * from modreq.files x where x.message_id is null and case$t$,
        $t$'can_add', not public.ro_is_sup_user(), 'comments', true,$t$],
      array[$t$from (select * from modreq.files x where case$t$,
        $t$'can_add', not public.ro_is_sup_user(),$t$]),
    ('modreq.file_ok(text)', '17f501876f4736339372263027415853', 'a8e582193089b2e26a988ff26530711a',
      array[$t$    and not exists (select 1 from modreq.files f where f.path = p_name and f.message_id is not null and not modreq.reads_request(f.request_id))
    and not exists (select 1 from modreq.requests r where r.image_path$t$],
      array[$t$    and not exists (select 1 from modreq.requests r where r.image_path$t$])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجزء رقم % في % مش موجود مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    execute d;
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع (md5 %)', r.sig, h; end if;
  end loop;
end $p$;
drop policy modification_request_comment_files_select on storage.objects;
drop function public.modification_request_comment_files(uuid, uuid, text, jsonb), public.modification_request_comment_file_allowed(text), modreq.message_files_attach(jsonb, uuid, bigint), modreq.reads_request(uuid);
alter table modreq.files drop column message_id;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
