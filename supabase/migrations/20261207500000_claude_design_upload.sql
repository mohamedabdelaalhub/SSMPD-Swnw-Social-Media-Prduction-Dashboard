-- Claude Creative can upload the design of an item it is designing (main chat 7, 2026-12-07, after the 2026-12-06 incident).
-- Live storage log: the gateway's op=upload_image (Claude Creative's own JWT) → POST /object/content-designs/<item>/<uuid>/output.png
-- → 403 «new row violates row-level security policy for table "objects"» (42501), while staff uploads to the same bucket work.
-- The only INSERT policy for output/source PNGs, «private design upload» (20261006_private_design_files.sql), calls
-- can_write_private_design(), which for a designer needs assigned_designer = me OR created_by = me (never «nobody assigned»),
-- and for an approver needs design_execution = 'ai'. guard_content_transition() (20261110_claude_design_direct.sql) lets a
-- designer work an item whose assigned_designer is NULL. So Claude could move an unassigned, staff-created image_post
-- through in_design but could not upload its PNG: the 502s, then a design-less schedule.
--
-- Fix (additive only — rule 11): one NEW permissive INSERT policy «claude design upload» on storage.objects for bucket
-- content-designs, backed by a NEW function claude_can_upload_design(). Policies are OR-ed, so nothing anyone could do before
-- changes; can_write_private_design(), «private design upload», the reel-cover policy and guard_content_transition() are
-- untouched. It only ever matches the Claude Creative account (my_admin_id() = a0fbdfee…) and only:
--   - bucket content-designs, owner_id = the caller, path <content_id>/<uuid>/(output|source).png (same shape as the staff policy);
--   - a sono / dr_dina item that is not a video, in in_design / needs_revision / final_approval
--     (never idea stages, ready_to_publish, scheduled or published);
--   - not given to another person: assigned_designer is NULL or Claude, or Claude created it (same rule as the designer
--     branch of guard_content_transition()).
-- No SELECT / UPDATE / DELETE policy is added: files stay immutable and reading stays as it was.
-- Rollback: supabase/rollbacks/20261207500000_claude_design_upload.rollback.sql
begin;
do $$ begin
  if to_regclass('storage.objects') is null or to_regclass('public.content_items') is null then
    raise exception 'شغّل الملف ده على قاعدة الداشبورد (storage.objects و content_items)'; end if;
  if exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'claude design upload')
     or to_regprocedure('public.claude_can_upload_design(uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.claude_can_upload_design(p_content_id uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select public.my_admin_id() = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid and exists (
    select 1 from public.content_items c
     where c.id = p_content_id
       and c.brand in ('sono', 'dr_dina')
       and c.content_format is distinct from 'video'
       and c.stage in ('in_design', 'needs_revision', 'final_approval')
       and (c.assigned_designer is null
            or c.assigned_designer = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid
            or c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid));
$function$;
revoke all on function public.claude_can_upload_design(uuid) from public, anon;
grant execute on function public.claude_can_upload_design(uuid) to authenticated;
comment on function public.claude_can_upload_design(uuid) is
  'Claude Creative only: may upload <item>/<uuid>/(output|source).png to content-designs for a non-video sono/dr_dina item in in_design/needs_revision/final_approval that is unassigned, assigned to Claude, or created by Claude (2026-12-07).';

create policy "claude design upload" on storage.objects for insert to authenticated with check (
  bucket_id = 'content-designs' and owner_id = (auth.uid())::text
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/(output|source)[.]png$'
  and public.claude_can_upload_design(case when split_part(name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                           then split_part(name, '/', 1)::uuid end));
commit;
