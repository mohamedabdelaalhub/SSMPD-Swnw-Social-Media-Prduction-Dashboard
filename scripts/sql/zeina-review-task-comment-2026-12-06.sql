-- Main chat 7 (2026-12-06): the task for the financial manager «مراجعة وردية زينة — 3 ملاحظات» was written as if the review had not
-- happened yet; Dr. Dina reviewed shift dd48c476 at 00:58Z («مطابقة»). This adds ONE comment from the owner's account, addressed to the
-- task's assignee, through the real RPC public.task_add_comment_to (no direct table writes, the task itself is not changed).
-- Stops if the task is not found exactly once, or is already done/cancelled, or the comment was already added.
-- ENDS IN ROLLBACK — main chat changes the last line to COMMIT with the owner's words.
begin;
set local lock_timeout = '5s';
select 'BEFORE' phase, t.id, t.title, t.status, a.name assignee, t.created_at,
       (select count(*) from public.task_updates u where u.task_id = t.id) updates
  from public.tasks t left join public.admins a on a.id = t.assignee_id
 where t.title like 'مراجعة وردية زينة%' and t.created_at > '2026-12-05' order by t.created_at;
do $$
declare
  owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin');
  t public.tasks%rowtype; n int; c uuid;
  body constant text := $b$تحديث من المالك (6 ديسمبر) — المهمة دي اتكتبت قبل ما نعرف إن وردية زينة (5 ديسمبر) اتراجعت خلاص: د.دينا راجعتها الساعة 2:58 الفجر «مطابقة» (معدود 3,060 = متوقع 3,060) والفلوس اتحولت لخزينتها. المطلوب منك بدل المراجعة:
1) د.سما: هات الإيصال اللي مضت عليه — 140 ولا 300؟ لو 300 اعمل طلب صرف بالـ160 الباقيين (رصيدها يسمح) من الخزينة اللي فيها الفلوس، والاعتماد لشخص تاني.
2) الـ200 بتوع سالي اتسجلوا على وردية مازن (4 ديسمبر 11:19 بالليل: 50 + 150). لو الفلوس فعلاً كانت مع زينة، اعمل تحويل بين الخزن بـ200 من «خزينة مازن» للخزينة اللي استلمت فلوس زينة — مش تسوية فرق.
3) صرف د.سما 140 ود.أحمد علي 300 لسه مش متعلّمين «اتسلّم» — علّمهم بعد ما تتأكد من الإيصالات.
4) خزينة مازن: ما تعملش أي تسوية على حالات الفرق بتاعتها لحد قرار المالك — فيه تقرير سطر بسطر عند المالك.$b$;
begin
  if owner_u is null then raise exception 'حساب المالك مش موجود'; end if;
  select count(*) into n from public.tasks where title like 'مراجعة وردية زينة%' and created_at > '2026-12-05';
  if n <> 1 then raise exception 'لقيت % مهمة بالعنوان ده — لازم واحدة بس', n; end if;
  select * into t from public.tasks where title like 'مراجعة وردية زينة%' and created_at > '2026-12-05';
  if t.status in ('done', 'completed', 'cancelled') then raise exception 'المهمة حالتها % — راجع', t.status; end if;
  if exists (select 1 from public.task_updates u where u.task_id = t.id and u.body like 'تحديث من المالك (6 ديسمبر)%') then raise exception 'التعليق اتضاف قبل كده'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  c := public.task_add_comment_to(t.id, body, '[]'::jsonb, t.assignee_id);
  execute 'reset role';
  raise notice 'COMMENT % on task % (assignee %)', c, t.id, t.assignee_id;
end $$;
select 'AFTER' phase, u.id, u.created_at, left(u.body, 80) body from public.task_updates u join public.tasks t on t.id = u.task_id
 where t.title like 'مراجعة وردية زينة%' and t.created_at > '2026-12-05' order by u.created_at desc limit 3;
rollback;   -- change to COMMIT to apply (main chat, owner's words)
