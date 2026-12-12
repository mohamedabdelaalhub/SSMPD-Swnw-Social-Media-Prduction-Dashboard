-- تراجع 20261212500000_content_previews: يشيل دالة التعبئة وسياسة القراءة، فالداشبورد يرجع يعرض من Drive زي الأول
-- (الواجهة بترجع لـ Drive لوحدها لما النسخة الخفيفة متتقريش). الـ bucket ونسخه بيفضلوا (مش بنمسح ملفات من هنا)؛
-- لو عايز تشيلهم: امسح ملفات «content-previews» من لوحة التخزين وبعدين الـ bucket.
begin;
drop function if exists public.content_preview_backfill_candidates(uuid,integer);
drop policy if exists "content preview view" on storage.objects;
commit;
