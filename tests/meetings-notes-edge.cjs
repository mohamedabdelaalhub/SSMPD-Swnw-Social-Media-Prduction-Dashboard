// ci:fast
// «الاجتماعات» (owner 2026-12-15): the shared Gemini-notes reader (doc id from every link shape, Google-only links, token refresh, read-only
// metadata + plain-text export, Arabic errors for not shared / not a doc / Google down / too big) and the edge function shape (managers only,
// super admin links, read-only scope, the refresh token never returned or logged). Fake fetch, fake doc only.
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mtg-'));
require('./helpers/esbuild.cjs')(['supabase/functions/_shared/meeting-notes.ts', '--bundle', '--format=cjs', '--log-level=error', `--outfile=${dir}/m.cjs`], { stdio: 'inherit' });
const M = require(dir + '/m.cjs');
const res = (status, body, text) => ({ ok: status >= 200 && status < 300, status, json: async () => body, text: async () => text || '' });
(async () => {
  assert.equal(M.SCOPE, 'https://www.googleapis.com/auth/drive.readonly');
  const id = '1AbCdEfGhIjKlMnOpQrStUv';
  for (const u of ['https://docs.google.com/document/d/' + id + '/edit?usp=sharing', 'https://docs.google.com/document/u/0/d/' + id, 'https://drive.google.com/file/d/' + id + '/view',
    'https://drive.google.com/open?id=' + id, '  ' + id + '  ']) assert.equal(M.docIdFrom(u), id, u);
  for (const u of ['', 'hello', 'https://docs.google.com/document/d/short/edit', 'abc']) assert.equal(M.docIdFrom(u), null, u);
  assert.equal(M.isGoogleLink('https://docs.google.com/document/d/x'), true);
  for (const u of ['http://docs.google.com/document/d/x', 'https://docs.google.com.evil.test/d/x', 'https://evilgoogle.com/x', 'not a link']) assert.equal(M.isGoogleLink(u), false, u);

  // token refresh: the refresh token goes only to Google's token endpoint
  let seen = [];
  const env = n => ({ GOOGLE_OAUTH_CLIENT_ID: 'cid', GOOGLE_OAUTH_CLIENT_SECRET: 'sec' })[n];
  assert.equal(await M.accessToken('r1', env, async (url, init) => { seen.push([url, String(init.body)]); return res(200, { access_token: 'at1' }); }), 'at1');
  assert.equal(seen[0][0], 'https://oauth2.googleapis.com/token');assert.match(seen[0][1], /refresh_token=r1/);assert.match(seen[0][1], /grant_type=refresh_token/);
  await assert.rejects(M.accessToken('r1', env, async () => res(400, { error: 'invalid_grant' })), /اربط حساب جوجل/);

  // read: metadata then export, text cleaned
  seen = [];
  const ok = async (url, init) => { seen.push([url, init.headers.Authorization]);
    return url.includes('/export') ? res(200, null, '﻿اجتماع\r\nالخطوات التالية\r\n* [All] شيء') : res(200, { name: 'اجتماع - ملاحظات بواسطة Gemini', mimeType: 'application/vnd.google-apps.document', createdTime: '2026-12-13T17:00:00Z' }); };
  const r = await M.readNotes(id, 'at1', ok);
  assert.deepEqual(r, { title: 'اجتماع - ملاحظات بواسطة Gemini', created: '2026-12-13T17:00:00Z', text: 'اجتماع\nالخطوات التالية\n* [All] شيء' });
  assert.ok(seen.every(s => s[1] === 'Bearer at1' && s[0].startsWith('https://www.googleapis.com/drive/v3/files/' + id)));
  assert.match(seen[1][0], /mimeType=text%2Fplain/);
  await assert.rejects(M.readNotes(id, 't', async () => res(404, {})), /مش شايف الملف ده/);
  await assert.rejects(M.readNotes(id, 't', async () => res(403, {})), /مش شايف الملف ده/);
  await assert.rejects(M.readNotes(id, 't', async () => res(500, {})), /جوجل ما ردّش/);
  await assert.rejects(M.readNotes(id, 't', async () => res(200, { mimeType: 'application/pdf' })), /مش ملف جوجل دوكس/);
  await assert.rejects(M.readNotes(id, 't', async url => url.includes('/export') ? res(500, null) : res(200, { mimeType: 'application/vnd.google-apps.document' })), /مقدرتش أقرا الملف/);
  await assert.rejects(M.readNotes(id, 't', async url => url.includes('/export') ? res(200, null, 'x'.repeat(200001)) : res(200, { mimeType: 'application/vnd.google-apps.document' })), /الملف كبير قوي/);

  // part 2: the Meet link + each invited person's Google Calendar (calendar.events scope, optional)
  assert.equal(M.CAL_SCOPE, 'https://www.googleapis.com/auth/calendar.events');
  const mi = { title: 'اجتماع الإدارة', starts_at: '2026-12-27T16:00:00Z', duration_min: 60, emails: ['A@x.test', 'a@x.test', 'bad', 'b@x.test'], agenda: ['متابعة', ' ', 'الباقات'], repeat: 'biweekly', key: 'k-1' };
  const eb = M.eventBody(mi, true);
  assert.deepEqual(eb.attendees, [{ email: 'a@x.test' }, { email: 'b@x.test' }]);assert.equal(eb.end.dateTime, '2026-12-27T17:00:00.000Z');
  assert.equal(eb.description, 'الأجندة:\n1. متابعة\n2. الباقات');assert.deepEqual(eb.recurrence, ['RRULE:FREQ=WEEKLY;INTERVAL=2']);
  assert.equal(eb.conferenceData.createRequest.conferenceSolutionKey.type, 'hangoutsMeet');assert.equal(M.eventBody({ ...mi, repeat: 'none' }, false).conferenceData, undefined);
  assert.throws(() => M.eventBody({ ...mi, starts_at: 'x' }, true), /مش مفهوم/);
  seen = [];
  const cal = async (url, init) => { seen.push([url, init.method, init.headers.Authorization]); return res(200, { id: 'ev12345', hangoutLink: 'https://meet.google.com/abc-defg-hij' }); };
  assert.deepEqual(await M.saveMeet(mi, 'at2', null, cal), { meet_url: 'https://meet.google.com/abc-defg-hij', event_id: 'ev12345' });
  assert.equal(seen[0][1], 'POST');assert.match(seen[0][0], /^https:\/\/www\.googleapis\.com\/calendar\/v3\/calendars\/primary\/events\?conferenceDataVersion=1&sendUpdates=all$/);assert.equal(seen[0][2], 'Bearer at2');
  await M.saveMeet(mi, 'at2', 'ev12345', cal);assert.equal(seen[1][1], 'PATCH');assert.match(seen[1][0], /events\/ev12345\?/);
  await assert.rejects(M.saveMeet(mi, 't', null, async () => res(200, { id: 'ev12345', hangoutLink: 'https://evil.test/x' })), /ما عملش لينك ميت/);
  await assert.rejects(M.saveMeet(mi, 't', null, async () => res(403, {})), /مش مسموح له بالتقويم/);
  await assert.rejects(M.saveMeet(mi, 't', null, async () => res(500, {})), /جوجل ما ردّش/);
  assert.equal(await M.cancelMeet('ev12345', 't', async (url, init) => { assert.equal(init.method, 'DELETE'); return res(204, null); }), true);
  assert.equal(await M.cancelMeet('ev12345', 't', async () => res(410, null)), true);assert.equal(await M.cancelMeet('../x', 't', async () => { throw new Error('no call'); }), false);

  // edge function shape
  const src = fs.readFileSync('supabase/functions/meeting-notes/index.ts', 'utf8');
  assert.match(src, /r === "general_manager" \|\| r === "super_admin"/, 'managers only');
  assert.match(src, /if \(!me\.roles\.includes\("super_admin"\)\) return json\(\{ error: "ربط حساب جوجل للمالك/, 'only the super admin links Google');
  assert.match(src, /scope: SCOPE \+ " " \+ CAL_SCOPE/);assert.doesNotMatch(src, /auth\/drive"|auth\/drive\.file|documents"|gmail/, 'read-only Drive scope only');
  assert.doesNotMatch(src, /console\.(log|info|debug)/, 'nothing logged');
  assert.doesNotMatch(src.replace(/meeting_google_(finish|token)[^\n]*/g, ''), /refresh_token\s*[:,}]/, 'the refresh token is never sent back');
  assert.match(fs.readFileSync('supabase/config.toml', 'utf8'), /\[functions\.meeting-notes\]\s*\n(?:#[^\n]*\n)*verify_jwt = false/);
  console.log('PASS meeting-notes edge: doc id from every link shape, Google-only https links, token refresh, read-only metadata + plain-text export, Arabic errors (not shared, not a doc, Google down, too big), managers only, super admin links, drive.readonly scope (+ optional calendar.events for the Meet link), event body / create / update / cancel, nothing logged.');
})().catch(e => { console.error(e); process.exit(1); });
