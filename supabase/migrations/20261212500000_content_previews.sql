-- نسخ معاينة خفيفة للتصميمات اللي اتنقلت لجوجل درايف بعد النشر (طلب محمد 2026-12-12: «الصورة الواحدة بتاخد 30 ثانية»).
-- لما المادة بتتأرشف، صورها بتبقى على Drive بس، والداشبورد كان بيعرضها من Drive (بطيء ومحتاج تسجيل دخول جوجل).
-- هنا: bucket خاص «content-previews» فيه نسخة JPEG صغيرة (عرض 1080) لكل صورة اتأرشفت، والداشبورد بيعرضها من السيرفر،
-- ولو النسخة مش موجودة بيرجع لـ Drive زي الأول. الأصل يفضل على Drive زي ما هو. مفيش أي ملف بيتمسح ومفيش أي بيانات بتتغير.
-- المسار: <content_id>/<drive_file_id>.jpg — الـ id من رابط الدرايف نفسه، فالواجهة تعرف المسار من المادة لوحدها.
-- الكتابة من دالة content-archive-process بس (service_role). القراءة بنفس صلاحية قراءة التصميمات الخاصة.
-- التراجع: supabase/rollbacks/20261212500000_content_previews.rollback.sql
begin;
do $$ begin
 if to_regclass('public.content_archive_files') is null or to_regprocedure('public.can_read_private_design(uuid)') is null then
  raise exception 'شغّل الملف ده بعد أرشفة المحتوى (content_archive_files) وملفات التصميم الخاصة';
 end if;
end $$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('content-previews','content-previews',false,3145728,array['image/jpeg'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

-- قراءة بس، ولنفس اللي يقدر يشوف تصميم المادة. مفيش رفع/تعديل/مسح من المتصفح.
drop policy if exists "content preview view" on storage.objects;
create policy "content preview view" on storage.objects for select to authenticated using(
 bucket_id='content-previews'
 and public.can_read_private_design(case when name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-]+[.]jpg$'
  then split_part(name,'/',1)::uuid else null end));

-- الصور المؤرشفة اللي لسه ملهاش نسخة معاينة (للتعبئة على دفعات). service_role بس.
create or replace function public.content_preview_backfill_candidates(p_after uuid default null, p_limit integer default 20)
returns table(id uuid, content_id uuid, kind text, original_path text, drive_id text, storage_deleted_at timestamptz)
language sql stable security definer set search_path=public, storage as $$
 select f.id, f.content_id, f.kind, f.original_path, d.drive_id, f.storage_deleted_at
 from public.content_archive_files f
 cross join lateral (select coalesce(substring(f.drive_url from '/d/([A-Za-z0-9_-]+)'),
                                     substring(f.drive_url from '[?&]id=([A-Za-z0-9_-]+)'),
                                     f.drive_file_id) as drive_id) d
 where f.kind in ('design','slide','cover') and f.original_bucket='content-designs'
   and d.drive_id ~ '^[A-Za-z0-9_-]+$'
   and (p_after is null or f.id > p_after)
   and not exists(select 1 from storage.objects o
                  where o.bucket_id='content-previews' and o.name=f.content_id::text||'/'||d.drive_id||'.jpg')
 order by f.id
 limit greatest(1, least(coalesce(p_limit,20),100));
$$;
revoke all on function public.content_preview_backfill_candidates(uuid,integer) from public, anon, authenticated;
grant execute on function public.content_preview_backfill_candidates(uuid,integer) to service_role;
commit;
