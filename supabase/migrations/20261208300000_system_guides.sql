-- «دليل النظام» (owner 2026-12-08: «اعمل شكل دليل النظام» → approved mockup docs/ui-references/mockups/system-guides.html, «موافق»).
-- A tab for every role: each employee sees the guides of his own roles (admins.role + admin_extra_roles); super_admin and
-- general_manager see every guide, a role filter and «مين قرا إيه». A guide is read inside the dashboard page by page
-- (page images) with a TOC, «تنزيل PDF», search over titles + page titles, and «قريته ✓».
--
-- * public.system_guides: one row per guide (roles text[] = admins.role keys). «جديد» = updated_at in the last 7 days (computed
--   in the screen). version goes up when a new PDF is published → «قريته» goes back to «لسه».
-- * public.guide_reads: (admin_id, guide_id, version) — one row per employee per version read.
-- * Files: private Storage bucket «system-guides», path <guide_id>/v<version>/guide.pdf and <guide_id>/v<version>/p-<NNN>.webp.
--   The browser never lists the bucket: guide_page_urls() checks access and returns the PATHS; the browser then asks Storage for
--   short signed URLs (allowed by the SELECT policy, which runs the same access check). No insert/update/delete policy — files are
--   uploaded with the service role by scripts/publish-guide.mjs.
-- * RLS: system_guides SELECT = active and (one of my roles ∈ roles, or super_admin / general_manager); guide_reads SELECT = my
--   rows, or all for super_admin / general_manager. No direct INSERT / UPDATE / DELETE from the browser on either table.
-- * RPCs (SECURITY DEFINER, role checked inside): mark_guide_read, guide_page_urls, guide_reads_matrix (super / GM),
--   upsert_system_guide (super_admin; the publish script uses it with the service role).
-- No existing data is touched. Rollback: supabase/rollbacks/20261208300000_system_guides.rollback.sql
begin;

do $g$ begin
  if to_regprocedure('public.has_any_role(text[])') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'دوال الصلاحيات (has_any_role / my_admin_id) مش موجودة'; end if;
  if to_regclass('public.system_guides') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then raise exception 'Storage مش موجود على السيرفر'; end if;
end $g$;

create table public.system_guides (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,60}$'),
  title text not null check (length(btrim(title)) between 2 and 120),
  summary text not null default '' check (length(summary) <= 300),
  roles text[] not null default '{}'::text[],
  pages int not null default 0 check (pages between 0 and 500),
  page_titles jsonb not null default '[]'::jsonb check (jsonb_typeof(page_titles) = 'array'),
  pdf_path text check (pdf_path is null or length(pdf_path) <= 200),
  pages_prefix text check (pages_prefix is null or length(pages_prefix) <= 200),
  version int not null default 1 check (version >= 1),
  sort int not null default 100,
  is_active boolean not null default true,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.guide_reads (
  admin_id uuid not null references public.admins(id) on delete cascade,
  guide_id uuid not null references public.system_guides(id) on delete cascade,
  version int not null,
  read_at timestamptz not null default now(),
  primary key (admin_id, guide_id, version)
);
create index guide_reads_guide_idx on public.guide_reads(guide_id, version);

-- may the signed-in employee open this guide?
create function public.system_guide_visible(p_roles text[], p_active boolean) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_active, false) and public.my_admin_id() is not null
     and (public.has_any_role(array['super_admin', 'general_manager']) or public.has_any_role(coalesce(p_roles, '{}'::text[])))
$$;
revoke all on function public.system_guide_visible(text[], boolean) from public, anon;
grant execute on function public.system_guide_visible(text[], boolean) to authenticated;

alter table public.system_guides enable row level security;
alter table public.guide_reads enable row level security;
revoke all on public.system_guides, public.guide_reads from public, anon, authenticated;
grant select on public.system_guides, public.guide_reads to authenticated;
create policy system_guides_read on public.system_guides for select to authenticated
  using (public.system_guide_visible(roles, is_active));
create policy guide_reads_read on public.guide_reads for select to authenticated
  using (admin_id = public.my_admin_id() or public.has_any_role(array['super_admin', 'general_manager']));
-- deliberately no insert / update / delete policy on either table: writes go through the functions below

-- the private bucket (pdf + page images)
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('system-guides', 'system-guides', false, 26214400, array['application/pdf', 'image/webp', 'image/jpeg', 'image/png']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- a file <guide_id>/v<version>/… may be read when its guide is visible to me
create function public.system_guide_file_allowed(p_name text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/v[0-9]{1,4}/[a-z0-9._-]{1,60}$'
     and exists (select 1 from public.system_guides g
                  where g.id::text = split_part(p_name, '/', 1) and public.system_guide_visible(g.roles, g.is_active))
$$;
revoke all on function public.system_guide_file_allowed(text) from public, anon;
grant execute on function public.system_guide_file_allowed(text) to authenticated;
drop policy if exists system_guides_files_select on storage.objects;
create policy system_guides_files_select on storage.objects for select to authenticated
  using (bucket_id = 'system-guides' and public.system_guide_file_allowed(name));
-- no insert / update / delete policy: files are published with the service role (scripts/publish-guide.mjs)

-- «قريته ✓»: records the guide's CURRENT version for me (idempotent). p_version must match it (a newer version → read it again).
create function public.mark_guide_read(p_guide uuid, p_version int default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); g public.system_guides%rowtype;
begin
  if me is null then raise exception 'سجّل دخول الأول'; end if;
  select * into g from public.system_guides where id = p_guide;
  if g.id is null or not public.system_guide_visible(g.roles, g.is_active) then raise exception 'الدليل ده مش متاح لدورك'; end if;
  if p_version is not null and p_version <> g.version then raise exception 'الدليل اتحدّث — افتحه تاني واقرا النسخة الجديدة'; end if;
  insert into public.guide_reads(admin_id, guide_id, version) values (me, g.id, g.version)
  on conflict (admin_id, guide_id, version) do nothing;
  return jsonb_build_object('guide_id', g.id, 'version', g.version,
    'read_at', (select r.read_at from public.guide_reads r where r.admin_id = me and r.guide_id = g.id and r.version = g.version));
end $$;
revoke all on function public.mark_guide_read(uuid, int) from public, anon;
grant execute on function public.mark_guide_read(uuid, int) to authenticated;

-- the storage paths of pages p_from..p_to (max 40 per call) + the pdf, after the access check. The browser signs them.
create function public.guide_page_urls(p_guide uuid, p_from int default 1, p_to int default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare g public.system_guides%rowtype; v_from int; v_to int;
begin
  select * into g from public.system_guides where id = p_guide;
  if g.id is null or not public.system_guide_visible(g.roles, g.is_active) then raise exception 'الدليل ده مش متاح لدورك'; end if;
  v_from := greatest(1, coalesce(p_from, 1));
  v_to := least(g.pages, coalesce(p_to, g.pages), v_from + 39);
  return jsonb_build_object('guide_id', g.id, 'version', g.version, 'pages', g.pages, 'bucket', 'system-guides',
    'pdf_path', g.pdf_path,
    'items', coalesce((select jsonb_agg(jsonb_build_object('n', n,
        'path', coalesce(g.pages_prefix, g.id::text || '/v' || g.version) || '/p-' || lpad(n::text, 3, '0') || '.webp',
        'title', coalesce(g.page_titles->>(n - 1), '')) order by n)
      from generate_series(v_from, v_to) n), '[]'::jsonb));
end $$;
revoke all on function public.guide_page_urls(uuid, int, int) from public, anon;
grant execute on function public.guide_page_urls(uuid, int, int) to authenticated;

-- «مين قرا إيه» (super_admin / general_manager): every active employee × the guides of his roles, read at the current version or not.
-- p_role: one role key or a comma list (a group, e.g. 'reception,customer_service').
create function public.guide_reads_matrix(p_role text default null, p_search text default null, p_limit int default 50, p_offset int default 0)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_q text := nullif(btrim(coalesce(p_search, '')), ''); v_lim int := least(greatest(coalesce(p_limit, 50), 1), 200);
        v_off int := greatest(coalesce(p_offset, 0), 0); v_total int; v_rows jsonb;
begin
  if not public.has_any_role(array['super_admin', 'general_manager']) then raise exception 'للسوبر أدمن والمدير العام بس'; end if;
  with emp as (
    select a.id, a.name, a.role,
           array(select distinct x from unnest(array[a.role] || coalesce((select array_agg(e.role) from public.admin_extra_roles e where e.admin_id = a.id), '{}'::text[])) x where x is not null) as roles
      from public.admins a
     where a.active and a.user_id is not null
       and (coalesce(p_role, '') = '' or a.role = any(string_to_array(p_role, ','))
            or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = any(string_to_array(p_role, ','))))
       and (v_q is null or coalesce(a.name, '') ilike '%' || v_q || '%')
  ), cnt as (select count(*)::int n from emp),
  page as (select * from emp order by name nulls last, id limit v_lim offset v_off)
  select (select n from cnt),
         coalesce(jsonb_agg(jsonb_build_object('admin_id', p.id, 'name', p.name, 'role', p.role,
           'guides', coalesce((select jsonb_agg(jsonb_build_object('guide_id', g.id, 'title', g.title,
               'read', exists (select 1 from public.guide_reads r where r.admin_id = p.id and r.guide_id = g.id and r.version = g.version))
               order by g.sort, g.title)
             from public.system_guides g where g.is_active and g.roles && p.roles), '[]'::jsonb)) order by p.name nulls last, p.id), '[]'::jsonb)
    into v_total, v_rows from page p;
  return jsonb_build_object('total', coalesce(v_total, 0), 'limit', v_lim, 'offset', v_off, 'rows', v_rows);
end $$;
revoke all on function public.guide_reads_matrix(text, text, int, int) from public, anon;
grant execute on function public.guide_reads_matrix(text, text, int, int) to authenticated;

-- publish / edit a guide (super_admin, or the service role from scripts/publish-guide.mjs). p_bump = a new PDF → version + 1.
create function public.upsert_system_guide(p jsonb, p_bump boolean default false) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare g public.system_guides%rowtype; v_id uuid := nullif(p->>'id', '')::uuid;
        v_roles text[] := array(select jsonb_array_elements_text(coalesce(p->'roles', '[]'::jsonb)));
        v_titles jsonb := coalesce(p->'page_titles', '[]'::jsonb);
begin
  if coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'role', current_setting('request.jwt.claim.role', true), '') <> 'service_role'
     and not public.has_any_role(array['super_admin']) then
    raise exception 'للسوبر أدمن بس'; end if;
  if jsonb_typeof(v_titles) <> 'array' then raise exception 'عناوين الصفحات لازم تبقى قايمة'; end if;
  if v_id is null then select id into v_id from public.system_guides where slug = p->>'slug'; end if;
  if v_id is null then
    insert into public.system_guides(slug, title, summary, roles, pages, page_titles, pdf_path, pages_prefix, sort, is_active, created_by)
    values (p->>'slug', p->>'title', coalesce(p->>'summary', ''), v_roles, coalesce((p->>'pages')::int, jsonb_array_length(v_titles)),
            v_titles, nullif(p->>'pdf_path', ''), nullif(p->>'pages_prefix', ''), coalesce((p->>'sort')::int, 100),
            coalesce((p->>'is_active')::boolean, true), public.my_admin_id())
    returning * into g;
  else
    update public.system_guides set
      slug = coalesce(p->>'slug', slug), title = coalesce(p->>'title', title), summary = coalesce(p->>'summary', summary),
      roles = case when p ? 'roles' then v_roles else roles end,
      pages = coalesce((p->>'pages')::int, pages), page_titles = case when p ? 'page_titles' then v_titles else page_titles end,
      pdf_path = case when p ? 'pdf_path' then nullif(p->>'pdf_path', '') else pdf_path end,
      pages_prefix = case when p ? 'pages_prefix' then nullif(p->>'pages_prefix', '') else pages_prefix end,
      sort = coalesce((p->>'sort')::int, sort), is_active = coalesce((p->>'is_active')::boolean, is_active),
      version = version + case when p_bump then 1 else 0 end, updated_at = now()
     where id = v_id returning * into g;
    if g.id is null then raise exception 'الدليل ده مش موجود'; end if;
  end if;
  return jsonb_build_object('id', g.id, 'slug', g.slug, 'version', g.version, 'pages', g.pages);
end $$;
revoke all on function public.upsert_system_guide(jsonb, boolean) from public, anon;
grant execute on function public.upsert_system_guide(jsonb, boolean) to authenticated, service_role;
commit;
