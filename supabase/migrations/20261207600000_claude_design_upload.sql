-- Claude Creative can upload and save the design of an item it is designing (main chat 7, 2026-12-07, after the 2026-12-06
-- incident). Live storage log: the gateway's op=upload_image (Claude Creative's own JWT) → POST
-- /object/content-designs/<item>/<uuid>/output.png → 403 «new row violates row-level security policy for table "objects"»
-- (42501), while staff uploads to the same bucket work.
-- The INSERT policy for output/source PNGs, «private design upload» (20261006_private_design_files.sql), and the two save RPCs
-- the runs call right after the upload (save_private_design_version for image_post, save_private_carousel for carousel) all
-- check can_write_private_design(), which for a designer needs assigned_designer = me OR created_by = me (never «nobody
-- assigned») and for an approver needs design_execution = 'ai'. guard_content_transition() (20261110_claude_design_direct.sql)
-- lets a designer work an item whose assigned_designer is NULL. So Claude could move an unassigned, staff-created image_post
-- through in_design but could neither upload nor save its PNG: the 502s, then a design-less schedule.
--
-- Fix — one narrow Claude-only case, everyone else exactly as before (rule 11):
--   1. NEW function claude_can_upload_design(): true only for the Claude Creative account (my_admin_id() = a0fbdfee…) on a
--      sono / dr_dina item that is not a video, in in_design / needs_revision / final_approval (never idea stages,
--      ready_to_publish, scheduled or published), and not given to another person: assigned_designer is NULL or Claude, or
--      Claude created it (same rule as the designer branch of guard_content_transition()).
--   2. NEW permissive INSERT policy «claude design upload» on storage.objects (bucket content-designs, owner_id = caller,
--      <content_id>/<uuid>/(output|source).png). Policies are OR-ed: «private design upload» is untouched.
--   3. save_private_design_version() and save_private_carousel(): their LIVE body is kept as it is; the one permission check
--      «public.can_write_private_design(p_content_id)» becomes «(public.can_write_private_design(p_content_id) or
--      public.claude_can_upload_design(p_content_id))». Nothing else in them changes (format, URL prefix, object owner,
--      base-version and slide checks stay). The exact live definitions are saved first in
--      public.claude_design_upload_saved_defs and the rollback puts them back byte for byte. If a live body does not contain
--      that check exactly once, the file stops before changing anything.
-- can_write_private_design() itself is NOT changed, so the paid design-generation RPCs and every other caller are unaffected.
-- No SELECT / UPDATE / DELETE policy is added: files stay immutable and reading stays as it was.
-- Rollback: supabase/rollbacks/20261207600000_claude_design_upload.rollback.sql
begin;
do $$ begin
  if to_regclass('storage.objects') is null or to_regclass('public.content_items') is null
     or to_regprocedure('public.can_write_private_design(uuid)') is null
     or to_regprocedure('public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)') is null
     or to_regprocedure('public.save_private_carousel(uuid,text[],jsonb)') is null then
    raise exception 'شغّل الملف ده على قاعدة الداشبورد (storage.objects و content_items ودوال حفظ التصميم)'; end if;
  if exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'claude design upload')
     or to_regprocedure('public.claude_can_upload_design(uuid)') is not null
     or to_regclass('public.claude_design_upload_saved_defs') is not null then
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
  'Claude Creative only: may upload/save <item>/<uuid>/(output|source).png in content-designs for a non-video sono/dr_dina item in in_design/needs_revision/final_approval that is unassigned, assigned to Claude, or created by Claude (2026-12-07).';

create policy "claude design upload" on storage.objects for insert to authenticated with check (
  bucket_id = 'content-designs' and owner_id = (auth.uid())::text
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/(output|source)[.]png$'
  and public.claude_can_upload_design(case when split_part(name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                           then split_part(name, '/', 1)::uuid end));

-- the exact live bodies of the two save RPCs, for the rollback (no client access)
create table public.claude_design_upload_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.claude_design_upload_saved_defs enable row level security;
revoke all on public.claude_design_upload_saved_defs from public, anon, authenticated;

do $$
declare
  f text; d text; n int;
  old_check constant text := 'public.can_write_private_design(p_content_id)';
  new_check constant text := '(public.can_write_private_design(p_content_id) or public.claude_can_upload_design(p_content_id))';
begin
  foreach f in array array['public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)', 'public.save_private_carousel(uuid,text[],jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    n := (length(d) - length(replace(d, old_check, ''))) / length(old_check);
    if n <> 1 then
      raise exception '% : expected the check % exactly once in the live body, found % — review before applying', f, old_check, n;
    end if;
    insert into public.claude_design_upload_saved_defs (name, def) values (f, d);
    execute replace(d, old_check, new_check);
  end loop;
end $$;
commit;
