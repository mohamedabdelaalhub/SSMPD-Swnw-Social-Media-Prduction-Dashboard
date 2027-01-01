-- Rollback of 20261229710000_support_by_branch: every function letter by letter as before (checked by md5), the branch column of the questions and the helpers go, and a request that had no branch has none again.
-- Requests and questions written in between stay; the branch of those questions is lost.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_json(modreq.questions)', 'modreq.ask_json(modreq.questions)', '67ab97ee13c7e1f2e02dcf596b04e741', '20157e16875857512f6435e1fc28a0fb',
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'body', q.body, 'why'$t$],
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why'$t$]),
    ('modreq.q_line(modreq.questions)', 'modreq.q_line(modreq.questions)', '78a97cd933c27d327f4296a033a7d51f', '2ea2aa2257378eb24996b286e632f2d7',
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'who'$t$],
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'who'$t$]),
    ('modreq.row_json(modreq.requests,boolean)', 'modreq.row_json(modreq.requests,boolean)', '5bf092684d581de23163913b82c18f04', '915cd5ae95085d246657f95ce43d79d1',
      array[$t$'branch_name', coalesce(nullif(r.branch_name, ''), modreq.branch_name(r.branch_id))$t$],
      array[$t$'branch_name', r.branch_name$t$]),
    ('modreq.shared_items(uuid)', 'modreq.shared_items(uuid)', '77f915a2a3fe46e3d217854862787194', 'd4b74433dc71a4e4355890db5400e0a8',
      array[$t$where i.admin_id = p_me and i.removed_at is null and modreq.in_here(modreq.item_branch(i.question_id, i.request_id), (select modreq.branches_here())) order$t$,
        $t$'type', 'request', 'branch', modreq.branch_name(r.branch_id),$t$,
        $t$'type', 'question', 'branch', modreq.branch_name(q.branch_id),$t$],
      array[$t$where i.admin_id = p_me and i.removed_at is null order$t$,
        $t$'type', 'request',$t$,
        $t$'type', 'question',$t$]),
    ('modreq.on_item(uuid,uuid)', 'modreq.on_item(uuid,uuid)', '30bb292b0302eb7a3af483353307bcac', '1149ea9758bd986e9e50493844e851ea',
      array[$t$(p.question_id = p_question or p.request_id = p_request) and modreq.branch_ok(modreq.item_branch(p_question, p_request)))$t$],
      array[$t$(p.question_id = p_question or p.request_id = p_request))$t$]),
    ('public.claude_questions()', 'public.claude_questions()', '03e7f832ea622a5ba94217d77fe96db6', '284975b8c845ed25e15c8ccea028dc10',
      array[$t$x.status <> 'new' and not x.search_only and modreq.in_here(x.branch_id, here) order$t$,
        $t$q.status = 'new' and not q.search_only and modreq.in_here(q.branch_id, here))$t$,
        $t$'shared', modreq.shared_items(me), 'many', here is null or cardinality(here) > 1, 'elsewhere', modreq.elsewhere('question'), 'at', now(),$t$,
        $t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$],
      array[$t$x.status <> 'new' and not x.search_only order$t$,
        $t$q.status = 'new' and not q.search_only)$t$,
        $t$'shared', modreq.shared_items(me),$t$,
        $t$declare me uuid := public.my_admin_id();$t$]),
    ('public.claude_questions_all()', 'public.claude_questions_all()', 'a195481a23e9e59e9e0e112faf52fee4', '2eb8ddc08f612318c8f5fcabb5de1591',
      array[$t$where not x.search_only and modreq.in_here(x.branch_id, here) order$t$,
        $t$jsonb_build_object('many', here is null or cardinality(here) > 1, 'waiting', (select count(*) from modreq.questions w where w.status = 'new' and modreq.in_here(w.branch_id, here)),$t$,
        $t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$],
      array[$t$where not x.search_only order$t$,
        $t$jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),$t$,
        $t$AS $function$
begin$t$]),
    ('public.claude_questions_seen()', 'public.claude_questions_seen()', 'ed8e43befae98072e0f71abfd50016ac', '8882a314a060410a7efb9810a3552ac0',
      array[$t$and status = 'new' and seen_at is null and modreq.in_here(branch_id, (select modreq.branches_here()));$t$],
      array[$t$and status = 'new' and seen_at is null;$t$]),
    ('public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', '3d236ffb9c85fdc1589be1c3e7659fb7', 'ae91c618147a09e6313c39861d37f0a0',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_done(uuid)', 'public.claude_question_done(uuid)', '6d2f49f883693287d5ae14e748bf8d06', '3aeab82992a4930e698f86f2dd9c30fc',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_answer(uuid,text,text,text)', 'a29337842fe859e7fcde5600410e3292', '233835f234304fc915cff05211aaacdf',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_answer_files(uuid,text,text,text,jsonb)', 'public.claude_question_answer_files(uuid,text,text,text,jsonb)', 'f5070a48a1a633978e449f3ce935969f', '0c048a0ece2305ad45c126766d7d6cdf',
      array[$t$admin_id = public.my_admin_id() and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$admin_id = public.my_admin_id() for update;$t$]),
    ('public.claude_question_message(uuid,uuid,text,text)', 'public.claude_question_message(uuid,uuid,text,text)', '3eff43b0f66a4ec782bab3a78ce13003', '4686cfe8ad4c91d0b342315c4d434079',
      array[$t$where x.id = p_id and not x.search_only and modreq.branch_ok(x.branch_id) and ($t$],
      array[$t$where x.id = p_id and not x.search_only and ($t$]),
    ('public.claude_question_docs(boolean)', 'public.claude_question_docs(boolean)', '1cef3b1ee9740b55dd895013795ab703', '89838a0c1eb4022387c77aa9ba74290c',
      array[$t$where (every or q.admin_id = me) and modreq.in_here(q.branch_id, (select modreq.branches_here())))$t$],
      array[$t$where every or q.admin_id = me)$t$]),
    ('public.claude_question_doc_allowed(text)', 'public.claude_question_doc_allowed(text)', 'a63f0e86b634e73860a913d3becedaca', 'a199388dc5948b8f0e2cb2864f767873',
      array[$t$where d.path = p_name and modreq.branch_ok(q.branch_id) and ($t$],
      array[$t$where d.path = p_name and ($t$]),
    ('public.claude_question_picture_allowed(text)', 'public.claude_question_picture_allowed(text)', 'f4795d3f0a48a5c22355e66ea441a9e6', '541a8218caeb343a4e4e8c457d73802e',
      array[$t$where p_name = any(q.pictures) and modreq.branch_ok(q.branch_id) and ($t$],
      array[$t$where p_name = any(q.pictures) and ($t$]),
    ('public.claude_question_file_allowed(text,boolean)', 'public.claude_question_file_allowed(text,boolean)', 'ef725e0e5f6b2f9d8b1c26f9adf10962', '43d24d14a06d43ea24c8511caf7f9a4d',
      array[$t$not p_write and modreq.is_decider() end and modreq.file_ok(p_name) $t$],
      array[$t$not p_write and modreq.is_decider() end $t$]),
    ('public.claude_shared_file_allowed(text,text)', 'public.claude_shared_file_allowed(text,text)', 'abca2c23bb4722aa37aaca15bedc4e0d', '479166b67dfa24af082a71e488efacfa',
      array[$t$and p.removed_at is null and modreq.branch_ok(modreq.item_branch(p.question_id, p.request_id)) and case$t$],
      array[$t$and p.removed_at is null and case$t$]),
    ('public.claude_person_set(text,uuid,uuid,boolean)', 'public.claude_person_set(text,uuid,uuid,boolean)', '8a4f015bf6b2c70632e647c5754fb451', '08995b0e7d9c9b905ec1123ba22e3954',
      array[$t$then raise exception 'الحساب ده موقوف'; end if;
    if not modreq.in_here(modreq.item_branch(q, r), modreq.branches_of(p_admin)) then raise exception 'هذا الشخص ليس من فرع هذا الموضوع'; end if;$t$],
      array[$t$then raise exception 'الحساب ده موقوف'; end if;$t$]),
    ('public.modification_request_files(boolean)', 'public.modification_request_files(boolean)', '46e0a4b6a07ac400d487fd3a59f58b50', 'bf08ce1af2439d05f8cdbfff3eb5e78e',
      array[$t$else x.path like me || '/%' end and modreq.in_here(modreq.item_branch(x.question_id, x.request_id), (select modreq.branches_here())) order$t$],
      array[$t$else x.path like me || '/%' end order$t$]),
    ('public.modification_request_attachment_allowed(text,boolean)', 'public.modification_request_attachment_allowed(text,boolean)', 'bedc0a9583ca0200f86bc6ace1ae3992', '2dfeb3b518e9b1c5f86dfc8ca743ec34',
      array[$t$else modreq.is_decider() end) end and modreq.file_ok(p_name) $t$],
      array[$t$else modreq.is_decider() end) end $t$]),
    ('public.modification_request_file_allowed(text,boolean)', 'public.modification_request_file_allowed(text,boolean)', '3690d1c84ba73f0afad6ecddcdb43c96', '5f11c5ddba73e210a1af905295a6a987',
      array[$t$(not p_write and modreq.can_read_all())) and modreq.file_ok(p_name)$t$],
      array[$t$(not p_write and modreq.can_read_all()))$t$]),
    ('public.modification_request_comment(uuid,uuid,text)', 'public.modification_request_comment(uuid,uuid,text)', 'b24d361340e85da33b16179df386cef5', '380244b3c90cb4e7411bed800ff37d8c',
      array[$t$perform 1 from modreq.requests r where r.id = p_id and modreq.branch_ok(r.branch_id) and ($t$],
      array[$t$perform 1 from modreq.requests r where r.id = p_id and ($t$]),
    ('public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', 'public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', '8165fc4f572e6e55f1c3b3d0ed24d074', '14489e62db88f6dc58ce44e8feba38e0',
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;
  if not modreq.branch_ok(r.branch_id) then raise exception 'هذا الطلب في فرع غير متاح لك' using errcode = '42501'; end if;$t$],
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;$t$]),
    ('public.modification_request_followups(boolean)', 'public.modification_request_followups(boolean)', '5df1a99700f351378cc2ffe9d8327aa4', '1a3695dd6e62c27320780d4648cd04a9',
      array[$t$return jsonb_build_object('elsewhere', case when everyone then '[]'::jsonb else modreq.elsewhere('request') end, 'items', items,$t$,
        $t$where (everyone or created_by = me) and modreq.in_here(branch_id, here) order$t$,
        $t$allowed boolean := modreq.mgr(); here uuid[] := modreq.branches_here();$t$],
      array[$t$return jsonb_build_object('items', items,$t$,
        $t$where everyone or created_by = me order$t$,
        $t$allowed boolean := modreq.mgr();$t$]),
    ('public.modification_request_list(text)', 'public.modification_request_list(text)', '2078d65d3a7773e0b5188cad3bc768f4', '48b4b3af443b3d6f8e334ae4f7409349',
      array[$t$where (p_status is null or status = p_status) and modreq.in_here(branch_id, here) order$t$,
        $t$from modreq.requests where modreq.in_here(branch_id, here)),$t$,
        $t$return jsonb_build_object('many', here is null or cardinality(here) > 1,
    'counts'$t$,
        $t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$],
      array[$t$where p_status is null or status = p_status order$t$,
        $t$from modreq.requests),$t$,
        $t$return jsonb_build_object(
    'counts'$t$,
        $t$AS $function$
begin$t$]),
    ('public.modification_request_mine()', 'public.modification_request_mine()', '8775b2b9ddf748a9982d6bd8ba721883', '28c91d7dc2fed3e7231cf0f8972bea7b',
      array[$t$where created_by = me and modreq.in_here(branch_id, here) order$t$,
        $t$return jsonb_build_object('at', now(), 'many', here is null or cardinality(here) > 1, 'branch', modreq.branch_name(public.write_branch_id()), 'is_manager'$t$,
        $t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$],
      array[$t$where created_by = me order$t$,
        $t$return jsonb_build_object('is_manager'$t$,
        $t$declare me uuid := public.my_admin_id();$t$]),
    ('public.modification_request_talks(boolean)', 'public.modification_request_talks(boolean)', '8f9963cfa53bf2ca1e9ec7bbbec0518c', '826d6dc1ea8431471fca6028abf9aa43',
      array[$t$where (every or x.created_by = me) and modreq.in_here(x.branch_id, (select modreq.branches_here())) order$t$],
      array[$t$where every or x.created_by = me order$t$]),
    ('public.modification_request_notify_allowed(uuid)', 'public.modification_request_notify_allowed(uuid)', 'fa921b0c449358e3caaf27f3d4508462', '60692c0a03bd5fecf7d8ba5529c033ea',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then return false;$t$],
      array[$t$if not found then return false;$t$]),
    ('public.modification_request_requeue(uuid)', 'public.modification_request_requeue(uuid)', '990bacd285727a58a5cc49013c754bbe', 'ef49f9000e4799ca94df07f39c9b5cb1',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_set_status(uuid,text,text)', 'public.modification_request_set_status(uuid,text,text)', '13a31009e389df6838cd3f14e3519760', '171683f0aaccfb778ec99ed80ff07c8e',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_submit(jsonb)', 'public.modification_request_submit(jsonb)', '50801a65086dcaef1f730268ea4b4332', '2dbdec6ca7a05578fa2d1e05ee505bec',
      array[$t$execute 'select public.write_branch_id()' into bid;$t$,
        $t$if to_regprocedure('public.write_branch_id()') is not null$t$],
      array[$t$execute 'select public.active_branch_id()' into bid;$t$,
        $t$if to_regprocedure('public.active_branch_id()') is not null$t$]),
    ('modreq.ask_inbox_merge(jsonb)', 'modreq.ask_inbox_merge(jsonb)', '09e3e09e5475c9294d5df304e389b868', 'ca1899658af9f65425fdf6fe1c56da63',
      array[$t$where p.admin_id = me and p.removed_at is null and modreq.in_here(modreq.item_branch(p.question_id, p.request_id), here) and p.added_at$t$,
        $t$where modreq.in_here(z.branch_id, here) and (z.added or z.request_id$t$,
        $t$r.created_by = me mine, m.request_id, coalesce(r.branch_id, q.branch_id) branch_id
$t$,
        $t$where (own or q.admin_id = me) and modreq.in_here(q.branch_id, here) and q.thread_at$t$,
        $t$where not own and q.admin_id = me and modreq.in_here(q.branch_id, here)$t$,
        $t$own := modreq.is_decider() is true; here := modreq.branches_here();$t$,
        $t$nine timestamptz; w int := 0; here uuid[];$t$],
      array[$t$where p.admin_id = me and p.removed_at is null and p.added_at$t$,
        $t$where (z.added or z.request_id$t$,
        $t$r.created_by = me mine, m.request_id
$t$,
        $t$where (own or q.admin_id = me) and q.thread_at$t$,
        $t$where not own and q.admin_id = me$t$,
        $t$own := modreq.is_decider() is true;$t$,
        $t$nine timestamptz; w int := 0;$t$]),
    ('public.support_typing_now()', 'public.support_typing_now()', 'bad137948acc73d377da92cf0339129e', '054cf3ab108b2ceceece0e6afdf946ff',
      array[$t$where t.until > now() and modreq.in_here(coalesce(q.branch_id, r.branch_id), (select modreq.branches_here())) and ($t$],
      array[$t$where t.until > now() and ($t$]),
    ('modreq.push_reminders(uuid)', 'modreq.push_reminders(uuid)', 'f6955b5344e7ae87d1db7f5749dad90e', '03db95e542d8e1dca067951625024e28',
      array[$t$then perform set_config('modreq.every_branch', 'on', true); j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); perform set_config('modreq.every_branch', '', true); end if;$t$],
      array[$t$then j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); end if;$t$]),
    ('modreq.push_due()', 'modreq.push_due()', '4bcf963bda8ef03c875a679f6400278b', 'bb08676794436aaa06ccd09684792433',
      array[$t$'d', qs is null, 'b', br)$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.finished_at$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs);$t$,
        $t$and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs) and a.at$t$,
        $t$mine := '[]'; brs := modreq.branches_of(p.admin_id); seen :=$t$,
        $t$r jsonb := '[]'; mine jsonb; brs uuid[]; br text;$t$],
      array[$t$'d', qs is null)$t$,
        $t$select count(*) into n from modreq.questions q where q.finished_at$t$,
        $t$select count(*) into n from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q);$t$,
        $t$and modreq.push_waits(q) and a.at$t$,
        $t$mine := '[]'; seen :=$t$,
        $t$r jsonb := '[]'; mine jsonb;$t$]),
    ('modreq.ask(uuid,text,text,text[],boolean,text[],bigint,uuid)', 'modreq.ask(uuid,text,text,text[],boolean,text[],bigint)', '9872532befb3719fad6d58ec2081ab43', '6aba156eed1b21752b0e91b2176259b7',
      array[$t$pics, ab, br) returning$t$,
        $t$remind_at, pictures, about_id, branch_id)$t$,
        $t$x.body = btrim(p_body) and x.branch_id = br;$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, ab, p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$ab uuid; br uuid; pics$t$,
        $t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$],
      array[$t$pics, ab) returning$t$,
        $t$remind_at, pictures, about_id)$t$,
        $t$x.body = btrim(p_body);$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$ab uuid; pics$t$,
        $t$p_about bigint DEFAULT NULL::bigint)$t$]),
    ('modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint,uuid)', 'modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint)', '170579e8c158253b289d3a35061069bb', '0e83b1f22bf9865689393df0a2a487c2',
      array[$t$true, p_pictures, p_about, br);$t$,
        $t$and q.body = btrim(p_body) and q.branch_id = br;$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, (select a.id from modreq.questions a where a.number = p_about), p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$old boolean; br uuid;$t$,
        $t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$],
      array[$t$true, p_pictures, p_about);$t$,
        $t$and q.body = btrim(p_body);$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$old boolean;$t$,
        $t$p_about bigint DEFAULT NULL::bigint)$t$])) v(sig, after, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الملف مش مطبق، أو الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجزء رقم % في % مش موجود مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    if r.after <> r.sig then execute 'drop function ' || r.sig; end if;   -- one parameter less: two versions of one name would make a call ambiguous
    execute d;
    if r.after <> r.sig then execute format('revoke all on function %s from public, anon, authenticated, service_role', r.after); end if;
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.after)) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.after; end if;
  end loop;
end $p$;
drop index modreq.requests_branch, modreq.questions_branch;
drop trigger a_branch on modreq.questions;
drop trigger status_signal on modreq.requests;
alter table modreq.questions drop column branch_id;
alter table modreq.requests alter column branch_id drop not null, alter column branch_id drop default;
update modreq.requests set branch_id = null where branch_name = '';
drop function modreq.branch_name(uuid), modreq.branch_names(uuid[]), modreq.in_here(uuid, uuid[]), modreq.branches_here(), modreq.branch_ok(uuid), modreq.branches_of(uuid), modreq.item_branch(uuid, uuid), modreq.file_ok(text), modreq.question_branch(uuid, text, uuid), modreq.ask_branch(uuid, text, uuid, uuid), modreq.question_branch_fill(), modreq.new_replies(uuid), public.support_replies_seen(text, timestamptz), modreq.status_signal(), modreq.elsewhere(text), modreq.replies_since();
drop table modreq.looked;
do $$ begin if to_regclass('public.branch_rules') is not null then delete from public.branch_rules where table_name = 'modreq.looked'; end if; end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
