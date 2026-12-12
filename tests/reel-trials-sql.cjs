// ci:fast
// «تجارب الريلز» (20261212975000, PGlite): the REAL migration + rollback, with the real meta_publish_jobs (supabase/setup.sql),
// post_insights and social_settings table definitions.
//   rule:    off by default; on a trial day, the first Instagram reel of each page that the publisher sends is the trial (one per
//            page per day, atomic); a retry of the same job keeps its answer; a failed publish frees the day; not a trial day /
//            outside the window / not a reel / no Instagram / switched off → normal;
//   measure: only after 72 h AND an insights sync after the 72 h; the baseline is the median Instagram views of the page's normal
//            reels of the 14 days before (trials excluded);
//   who:     the screen for page manager / approver / GM / super; designer, customer service, an account with no admin row and
//            the AI account are refused (42501); only GM / super switch it on or off; the service functions are not callable by
//            authenticated / anon; the rollback drops everything.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const setup = fs.readFileSync('supabase/setup.sql', 'utf8');
  const cut = (src, a, b) => { const i = src.indexOf(a); assert.ok(i >= 0, 'found ' + a); return src.slice(i, src.indexOf(';', src.indexOf(b, i)) + 1); };
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create table public.admins(id uuid primary key, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.can_manage_all_content() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
    create function public.instinct_not_ai() returns boolean language sql stable as $$select coalesce(current_setting('test.ai',true),'') <> 'yes'$$;
    create table public.content_items(id uuid primary key default gen_random_uuid(), title text, content_format text);`);
  await db.exec(cut(setup, 'create or replace function public.touch_updated_at()', 'end $$'));
  await db.exec(cut(setup, 'create table if not exists public.meta_publish_jobs (', 'meta_publish_jobs_at_least_one_platform'));
  await db.exec(cut(fs.readFileSync('supabase/migrations/20261009_comments_links_post_insights.sql', 'utf8'), 'create table if not exists public.post_insights', 'synced_at timestamptz'));
  await db.exec(cut(fs.readFileSync('supabase/migrations/20261009_social_autopilot.sql', 'utf8'), 'create table if not exists public.social_settings', 'updated_at timestamptz'));

  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const P = { pm: U('01'), des: U('02'), appr: U('03'), gm: U('04'), sup: U('05'), cs: U('06'), des_gm: U('08'), ghost: U('99') };
  await db.exec(`insert into public.admins values ('${P.pm}','page_manager',true),('${P.des}','designer',true),('${P.appr}','approver',true),
      ('${P.gm}','general_manager',true),('${P.sup}','super_admin',true),('${P.cs}','customer_service',true),('${P.des_gm}','designer',true);
    insert into public.admin_extra_roles values ('${P.des_gm}','general_manager');`);

  const M = fs.readFileSync('supabase/migrations/20261212975000_reel_trials.sql', 'utf8');
  const code = M.replace(/--.*$/gm, '');
  assert.ok(!/\b(alter|drop)\s+(table|policy|view|function)\b/i.test(code.replace('alter table public.reel_trials enable row level security', '')), 'no existing table / policy / view / function is touched');
  assert.ok(!/create\s+policy/i.test(code), 'no policy: read only through the functions');
  const LIVE = fs.readFileSync('tests/reel-trials-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  assert.ok(/^begin;$/m.test(LIVE) && /\nrollback;\s*$/.test(LIVE) && !/^commit;/m.test(LIVE), 'the live dry-run always rolls back');
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  const one = async (sql) => (await db.query(sql)).rows[0];
  const today = (await one(`select (now() at time zone 'Africa/Cairo')::date::text d, extract(dow from (now() at time zone 'Africa/Cairo')::date)::int w`));
  const cfg0 = (await one(`select value v from public.social_settings where key='reel_trials'`)).v;
  assert.deepEqual(cfg0, { enabled: false, start: '2026-12-19', end: '2026-12-31', days: [6, 1, 3] }, 'off by default, Sat/Mon/Wed, 19–31 Dec');
  const setCfg = (o) => db.exec(`update public.social_settings set value = '${JSON.stringify(o)}'::jsonb where key='reel_trials'`);
  const ON = { enabled: true, start: today.d, end: today.d, days: [today.w] };

  const item = async (title, fmt) => (await one(`insert into public.content_items(title, content_format) values ('${title}','${fmt}') returning id`)).id;
  const job = async (cid, brand, ig = true, at = 'now()') => (await one(`insert into public.meta_publish_jobs(content_id, brand, scheduled_at, publish_facebook, publish_instagram)
      values ('${cid}','${brand}',${at},true,${ig}) returning id`)).id;
  const claim = async (j) => (await one(`select public.claim_reel_trial('${j}') c`)).c;

  const reel1 = await item('ريل ليزر كانديلا', 'video'), reel2 = await item('ريل تقويم', 'video'), img = await item('بوست صورة', 'image_post'), car = await item('كاروسيل', 'carousel');
  const dreel = await item('ريل د. دينا', 'video');
  // off → nothing is a trial
  const j1 = await job(reel1, 'sono');
  assert.equal(await claim(j1), false, 'switched off → normal');
  assert.equal((await one(`select count(*)::int n from public.reel_trials`)).n, 0);
  // outside the window / not a trial weekday
  await setCfg({ ...ON, start: '2020-01-01', end: '2020-01-02' }); assert.equal(await claim(j1), false, 'outside the window');
  await setCfg({ ...ON, days: [(today.w + 1) % 7] }); assert.equal(await claim(j1), false, 'not a trial weekday');
  await setCfg(ON);
  // not a reel / no Instagram → normal
  assert.equal(await claim(await job(img, 'sono')), false, 'an image is never a trial');
  assert.equal(await claim(await job(car, 'sono')), false, 'a carousel is never a trial');
  const fbOnly = await job(reel2, 'sono', false);
  assert.equal(await claim(fbOnly), false, 'Facebook only → no trial');
  assert.equal(await claim('00000000-0000-0000-0000-00000000dead'), false, 'unknown job');
  // the first reel of the day for the page is the trial, the second is not; the other page gets its own
  assert.equal(await claim(j1), true, 'first reel of the day = trial');
  assert.equal(await claim(j1), true, 'a retry of the same job keeps its answer');
  const j2 = await job(reel2, 'sono');
  assert.equal(await claim(j2), false, 'one trial per page per day');
  assert.equal(await claim(j2), false);
  const jd = await job(dreel, 'dr_dina');
  assert.equal(await claim(jd), true, 'Dr. Dina has her own trial that day');
  const row = await one(`select brand, trial_day::text d, status, content_id from public.reel_trials where job_id='${j1}'`);
  assert.deepEqual(row, { brand: 'sono', d: today.d, status: 'claimed', content_id: reel1 });
  // a failed publish frees the day; the failed job itself stays refused on retry
  await db.exec(`update public.reel_trials set status='failed' where job_id='${j1}'`);
  assert.equal(await claim(j1), false, 'the failed job is not retried as a trial');
  const j3 = await job(reel2, 'sono');
  assert.equal(await claim(j3), true, 'a failed publish frees the day for the next reel');
  // unsupported keeps the day used (Instagram would refuse the next one too) and answers false for that job
  await db.exec(`update public.reel_trials set status='unsupported' where job_id='${j3}'`);
  assert.equal(await claim(j3), false, 'unsupported → the retry goes out normally');
  assert.equal(await claim(await job(reel1, 'sono')), false, 'unsupported keeps the day used');
  // a live trial keeps its answer
  await db.exec(`update public.reel_trials set status='live', published_at=now() where job_id='${jd}'`);
  assert.equal(await claim(jd), true);

  // ---------- measuring ----------
  // the page's normal reels of the 2 weeks before (views 300, 400, 500 → median 400); one older than 14 days and a trial are left out
  const past = async (brand, fmt, days, views, mediaId = 'm') => {
    const c = await item('قديم', fmt);
    const j = await job(c, brand, true, `now() - interval '${days} days'`);
    await db.exec(`update public.meta_publish_jobs set status='published', published_at=now() - interval '${days} days', instagram_media_id='${mediaId}${j.slice(-4)}' where id='${j}';
      insert into public.post_insights(job_id, brand, content_id, published_at, ig_views, synced_at) values ('${j}','${brand}','${c}', now() - interval '${days} days', ${views}, now())`);
    return j;
  };
  for (const [d, v] of [[5, 300], [6, 400], [7, 500]]) await past('sono', 'video', d, v);
  await past('sono', 'video', 20, 9999);            // older than 14 days before the trial
  await past('sono', 'image_post', 5, 8888);        // not a reel
  await past('dr_dina', 'video', 5, 7777);          // the other page
  const oldTrial = await past('sono', 'video', 6, 5555);
  await db.exec(`insert into public.reel_trials(job_id, brand, trial_day, status, published_at) values ('${oldTrial}','sono', current_date - 30, 'measured', now() - interval '6 days')`);
  // the trial: published 4 days ago (after those reels → its baseline window is days 4–18)
  const tc = await item('ريل التجربة', 'video');
  const tj = await job(tc, 'sono', true, `now() - interval '4 days'`);
  await db.exec(`update public.meta_publish_jobs set status='published', published_at=now() - interval '4 days', instagram_media_id='trial1', instagram_permalink='https://www.instagram.com/reel/x/' where id='${tj}';
    insert into public.reel_trials(job_id, brand, content_id, trial_day, status, published_at) values ('${tj}','sono','${tc}', current_date - 4, 'live', now() - interval '4 days');
    insert into public.post_insights(job_id, brand, content_id, published_at, ig_views, ig_reach, ig_shares, ig_saves, raw, synced_at)
      values ('${tj}','sono','${tc}', now() - interval '4 days', 1300, 1100, 12, 9, '{"instagram_trial":{"follows":7}}', now() - interval '3 days' + interval '1 hour');`);
  const b = await one(`select median::numeric m, posts p from public.reel_trial_baseline('sono', now() - interval '4 days')`);
  assert.equal(Number(b.m), 400, 'median of 300/400/500 (old, image, other page and trial left out)'); assert.equal(b.p, 3);
  // the insights were read 1 h before 72 h → not measured yet
  assert.equal((await one(`select public.measure_reel_trials() n`)).n, 0, 'insights synced before the 72 h → wait');
  await db.exec(`update public.post_insights set synced_at = now(), ig_views = 1350 where job_id='${tj}'`);
  // the live Dr. Dina trial is only a few minutes old → not measured
  await db.exec(`insert into public.post_insights(job_id, brand, ig_views, synced_at) values ('${jd}','dr_dina', 50, now())`);
  assert.equal((await one(`select public.measure_reel_trials() n`)).n, 1, 'after 72 h and a sync after it → frozen');
  const m = await one(`select status, views_72h v, reach_72h r, shares_72h s, saves_72h sv, follows_72h f, baseline_views::numeric b, baseline_posts bp, measured_at is not null t from public.reel_trials where job_id='${tj}'`);
  assert.deepEqual({ ...m, b: Number(m.b) }, { status: 'measured', v: 1350, r: 1100, s: 12, sv: 9, f: 7, b: 400, bp: 3, t: true });
  assert.equal((await one(`select status from public.reel_trials where job_id='${jd}'`)).status, 'live');
  await db.exec(`update public.post_insights set ig_views = 99999 where job_id='${tj}'`);
  assert.equal((await one(`select public.measure_reel_trials() n`)).n, 0, 'measured once');
  assert.equal((await one(`select views_72h v from public.reel_trials where job_id='${tj}'`)).v, 1350, 'the 72 h number stays frozen');

  // ---------- the report ----------
  const rep = (await one(`select public.reel_trials_report() r`)).r;
  assert.equal(rep.enabled, true); assert.equal(rep.today, today.d);
  assert.equal(rep.upcoming.length, 1, 'today is the only trial day in the window'); assert.equal(rep.upcoming[0].day, today.d);
  const st = Object.fromEntries(rep.upcoming[0].pages.map((p) => [p.brand, p.state]));
  assert.deepEqual(st, { sono: 'unsupported', dr_dina: 'live' }, 'per page: the trial of the day');
  const res = Object.fromEntries(rep.results.map((r) => [r.job_id, r]));
  assert.ok(!res[j1], 'a failed trial is not listed');
  assert.equal(res[tj].views, 1350); assert.equal(Number(res[tj].baseline_views), 400); assert.equal(res[tj].follows, 7);
  assert.equal(res[tj].permalink, 'https://www.instagram.com/reel/x/'); assert.equal(res[tj].title, 'ريل التجربة');
  assert.ok(res[jd].hours_left >= 71 && res[jd].hours_left <= 72, 'live trial counts down: ' + res[jd].hours_left);
  assert.equal(res[jd].views, 50, 'live trial shows today\'s number');
  assert.equal(rep.tiles.measured, 2); assert.equal(rep.tiles.beat_normal, 1, 'the frozen old trial has no numbers → not «أعلى»');
  assert.equal(rep.tiles.follows, 7);
  assert.match(rep.lesson, /من 2 تجربة اتقاست، 1 جت أعلى من الريل العادي/);
  assert.match(rep.lesson, /«ريل التجربة» \(338٪ من العادي\)/);
  // a page with nothing scheduled shows «none»; a scheduled reel shows «planned»
  await setCfg({ ...ON, days: [0, 1, 2, 3, 4, 5, 6], end: (await one(`select (current_date + 3)::text d`)).d });
  const tomorrowJob = await job(await item('ريل بكرة', 'video'), 'dr_dina', true, `(((now() at time zone 'Africa/Cairo')::date + 1)::timestamp + interval '18 hours') at time zone 'Africa/Cairo'`);
  const rep2 = (await one(`select public.reel_trials_report() r`)).r;
  assert.equal(rep2.upcoming.length, 3, 'the next 3 trial days');
  const d1 = Object.fromEntries(rep2.upcoming[1].pages.map((p) => [p.brand, p]));
  assert.equal(d1.dr_dina.state, 'planned'); assert.equal(d1.dr_dina.title, 'ريل بكرة'); assert.equal(d1.sono.state, 'none');
  assert.ok(tomorrowJob);
  await setCfg(ON);

  // ---------- who ----------
  const as = async (who, sql, ai) => {
    await db.exec(`reset role; select set_config('test.admin','${who}',false); select set_config('test.ai','${ai ? 'yes' : ''}',false); set role authenticated;`);
    try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); }
  };
  const denied = (e) => e.code === '42501';
  for (const w of [P.pm, P.appr, P.gm, P.sup, P.des_gm]) {
    const o = (await as(w, `select public.reel_trials_overview() r`))[0].r;
    assert.equal(o.can_manage, [P.gm, P.sup, P.des_gm].includes(w), 'can_manage for ' + w);
    assert.equal(o.results.length, rep.results.length);
  }
  for (const w of [P.des, P.cs, P.ghost, '']) await assert.rejects(() => as(w, `select public.reel_trials_overview()`), denied, 'screen refused: ' + w);
  await assert.rejects(() => as(P.gm, `select public.reel_trials_overview()`, true), denied, 'the AI account is refused');
  for (const w of [P.pm, P.appr, P.des, '']) await assert.rejects(() => as(w, `select public.set_reel_trials_enabled(false)`), denied, 'switch refused: ' + w);
  await assert.rejects(() => as(P.gm, `select public.set_reel_trials_enabled(true)`, true), denied, 'the AI account cannot switch it');
  const off = (await as(P.gm, `select public.set_reel_trials_enabled(false) r`))[0].r;
  assert.equal(off.enabled, false); assert.equal(off.can_manage, true);
  const kept = (await one(`select value v from public.social_settings where key='reel_trials'`)).v;
  assert.deepEqual(kept, { ...ON, enabled: false }, 'switching keeps the window and the days');
  assert.equal(await claim(await job(await item('ريل بعد الإيقاف', 'video'), 'dr_dina')), false, 'off → the next reel is normal');
  const on = (await as(P.sup, `select public.set_reel_trials_enabled(true) r`))[0].r;
  assert.equal(on.enabled, true);
  await assert.rejects(() => as(P.gm, `select public.set_reel_trials_enabled(null)`), /اختار تشغيل أو إيقاف/);
  // the service functions and the table are not reachable from the browser roles
  for (const f of [`public.claim_reel_trial('${j1}')`, 'public.measure_reel_trials()', 'public.reel_trials_report()', `public.reel_trial_baseline('sono', now())`])
    await assert.rejects(() => as(P.sup, `select ${f}`), /permission denied/, 'authenticated cannot call ' + f);
  await assert.rejects(() => as(P.sup, `select * from public.reel_trials`), /permission denied/, 'no direct table read');
  await db.exec('set role anon');
  await assert.rejects(() => db.query(`select public.reel_trials_overview()`), /permission denied/);
  await assert.rejects(() => db.query(`select public.set_reel_trials_enabled(true)`), /permission denied/);
  await db.exec('reset role');
  await db.exec('set role service_role');
  assert.equal(typeof (await db.query(`select public.claim_reel_trial('${j1}') c`)).rows[0].c, 'boolean', 'the publisher (service_role) can claim');
  await db.query(`select public.measure_reel_trials()`); await db.query(`select public.reel_trials_report()`);
  await db.exec('reset role');
  // deleting a job removes its trial
  await db.exec(`delete from public.post_insights where job_id='${jd}'; delete from public.meta_publish_jobs where id='${jd}'`);
  assert.equal((await one(`select count(*)::int n from public.reel_trials where job_id='${jd}'`)).n, 0);

  // ---------- rollback ----------
  await db.exec(fs.readFileSync('supabase/rollbacks/20261212975000_reel_trials.rollback.sql', 'utf8'));
  assert.equal((await one(`select to_regclass('public.reel_trials') t`)).t, null, 'table dropped');
  for (const f of ['claim_reel_trial(uuid)', 'measure_reel_trials()', 'reel_trials_report()', 'reel_trials_overview()', 'set_reel_trials_enabled(boolean)', 'reel_trial_baseline(text,timestamp with time zone)'])
    assert.equal((await one(`select to_regprocedure('public.${f}') p`)).p, null, 'dropped ' + f);
  assert.equal((await one(`select count(*)::int n from public.social_settings where key='reel_trials'`)).n, 0, 'setting removed');
  assert.ok((await one(`select count(*)::int n from public.meta_publish_jobs`)).n > 0, 'publish jobs untouched');
  console.log('reel-trials-sql: OK');
})().catch((e) => { console.error(e); process.exit(1); });
