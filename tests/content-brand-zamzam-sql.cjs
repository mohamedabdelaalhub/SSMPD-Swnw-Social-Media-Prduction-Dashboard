// ci:fast
// «صفحة زمزم في إدارة المحتوى» (20261210500000, PGlite): the REAL migration + rollback over the real content_items brand check.
//   - a content item can be tagged 'zamzam'; 'sono' / 'dr_dina' unchanged; any other value still refused;
//   - a Zamzam item moves through the workflow but can never become 'scheduled' / 'published' (page not connected), not even
//     inserted that way or retagged to Zamzam while scheduled; Sono / Dr. Dina items schedule and publish as before;
//   - the publishing queue (meta_publish_jobs.brand) still refuses 'zamzam' — untouched;
//   - the rollback is refused while a Zamzam item exists, and restores the old check once none is left.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const setup = fs.readFileSync('supabase/setup.sql', 'utf8');
  const line = setup.split('\n').find(l => l.startsWith('alter table public.content_items add constraint content_items_brand_check'));
  assert.ok(line && /\('sono','dr_dina'\)/.test(line), 'fixture mirrors the live brand check');
  await db.exec(`create role authenticated; create role anon;
    create table public.content_items(id uuid primary key default gen_random_uuid(), title text, brand text, stage text not null default 'idea_selection');
    ${line}
    create table public.meta_publish_jobs(id uuid primary key default gen_random_uuid(), content_id uuid references public.content_items(id), brand text not null check (brand in ('sono','dr_dina')));`);
  const M = fs.readFileSync('supabase/migrations/20261210500000_content_brand_zamzam.sql', 'utf8');
  assert.ok(!/\b(insert|update|delete)\s+(into\s+)?public\./i.test(M.replace(/--.*$/gm, '').replace(/before insert or update of stage, brand/i, '')), 'the migration changes no row');
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  const one = async (sql) => (await db.query(sql)).rows[0];
  const z = (await one(`insert into public.content_items(title, brand) values ('مادة زمزم', 'zamzam') returning id`)).id;
  const s = (await one(`insert into public.content_items(title, brand) values ('مادة سونو', 'sono') returning id`)).id;
  await assert.rejects(() => db.query(`insert into public.content_items(title, brand) values ('x', 'other')`), /content_items_brand_check/);
  for (const st of ['initial_approval', 'in_design', 'final_approval', 'ready_to_publish']) await db.query(`update public.content_items set stage = $1 where id = $2`, [st, z]);
  for (const st of ['scheduled', 'published']) {
    await assert.rejects(() => db.query(`update public.content_items set stage = $1 where id = $2`, [st, z]), /صفحة زمزم على فيسبوك وإنستجرام لسه مش متوصلة/, 'Zamzam → ' + st + ' refused');
    await assert.rejects(() => db.query(`insert into public.content_items(title, brand, stage) values ('x', 'zamzam', $1)`, [st]), /لسه مش متوصلة/);
  }
  assert.equal((await one(`select stage from public.content_items where id = '${z}'`)).stage, 'ready_to_publish');
  // Sono: as before
  await db.query(`update public.content_items set stage = 'scheduled' where id = $1`, [s]);
  await db.query(`update public.content_items set stage = 'published' where id = $1`, [s]);
  // retagging a scheduled Sono item to Zamzam is refused; other edits of a published Sono item still work
  const s2 = (await one(`insert into public.content_items(title, brand, stage) values ('مجدولة', 'sono', 'scheduled') returning id`)).id;
  await assert.rejects(() => db.query(`update public.content_items set brand = 'zamzam' where id = $1`, [s2]), /لسه مش متوصلة/);
  await db.query(`update public.content_items set title = 'عنوان جديد' where id = $1`, [s]);
  // the publishing queue is untouched
  await assert.rejects(() => db.query(`insert into public.meta_publish_jobs(content_id, brand) values ($1, 'zamzam')`, [z]), /meta_publish_jobs_brand_check/);

  const RB = fs.readFileSync('supabase/rollbacks/20261210500000_content_brand_zamzam.rollback.sql', 'utf8');
  await assert.rejects(() => db.exec(RB), /فيه مواد محتوى لصفحة زمزم/); await db.exec('rollback');
  await db.query(`delete from public.content_items where brand = 'zamzam'`);
  await db.exec(RB);
  await assert.rejects(() => db.query(`insert into public.content_items(title, brand) values ('x', 'zamzam')`), /content_items_brand_check/, 'rollback restores the old check');
  assert.equal((await one(`select to_regprocedure('public.guard_zamzam_not_connected()') p`)).p, null);
  console.log('content-brand-zamzam-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
