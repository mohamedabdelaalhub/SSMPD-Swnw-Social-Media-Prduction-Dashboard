// ci:fast
// «إدارة المحتوى تتبع الفرع» (owner 2026-12-10: «الحاجات دي كلها المفروض ما تظهرش في زمزم. وإدارة المحتوى عايزين نعمل حسابات زمزم»).
// jsdom with the REAL workflow.js, content/render-review.js, content/render-publish.js (card) and content/content-branch-scope.js:
//   - زمزم picked → «إدارة المحتوى» shows no Sono / Dr. Dina item, only Zamzam ones, plus the teal «محتوى صفحة زمزم» line;
//   - سونو (default branch) picked → exactly the Sono + Dr. Dina + untagged items it showed before, no Zamzam item, no line;
//   - «كل الفروع» → all; context unknown → unchanged; another branch → nothing;
//   - the page picker («المادة دي لصفحة») offers زمزم only with Zamzam, سونو / د.دينا with Sono, all three with «كل الفروع»,
//     and always keeps the item's saved value; the Zamzam badge renders;
//   - تاب النشر: a Zamzam item has no «جدولة» / «نشر السوشيال الآن» (the server refuses them too) and says why; switching the card's
//     page back to سونو brings both buttons back; Sono items are unchanged.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('assert/strict'), path = require('path');
const root = path.resolve(__dirname, '..'), tick = () => new Promise(r => setImmediate(r)), src = f => fs.readFileSync(path.join(root, 'assets/js', f), 'utf8');
const ZZ = 'b0000000-0000-4000-8000-000000000002', SONO = 'b0000000-0000-4000-8000-000000000001', MGMT = 'b0000000-0000-4000-8000-000000000003';
const ids = [SONO, ZZ, MGMT];
const SCOPES = {
  zamzam: { all: false, id: ZZ, isDefault: false, ids },
  sono: { all: false, id: SONO, isDefault: true, ids },
  all: { all: true, id: null, isDefault: false, ids },
  mgmt: { all: false, id: MGMT, isDefault: false, ids },
  unknown: null,
};
const ITEMS = [
  { id: 's1', title: 'مادة سونو', brand: 'sono' },
  { id: 'd1', title: 'مادة دينا', brand: 'dr_dina' },
  { id: 'n1', title: 'مادة من غير صفحة', brand: null },
  { id: 'z1', title: 'مادة زمزم', brand: 'zamzam' },
].map(i => ({ content_format: 'image_post', stage: 'initial_approval', design_execution: 'human', created_by: 'pm', updated_at: new Date().toISOString(), ...i }));

(async () => {
  // ---- workflow.js: the Zamzam brand + the branch-aware picker ----
  const wf = new JSDOM('<body></body>', { runScripts: 'outside-only', url: 'https://example.test' }).window;
  wf.SSMPDI18n = { textHtml: s => s };
  let scope = SCOPES.zamzam;
  wf.SSMPDBranchScope = { ZAMZAM: ZZ, current: () => scope };
  wf.eval(src('workflow.js')); wf.eval(src('content/content-branch-scope.js'));
  const W = wf.SSMPDWorkflow;
  const opts = (sel) => { const d = wf.document.createElement('div'); d.innerHTML = W.brandSelectHtml('x', sel); return [...d.querySelectorAll('option')].map(o => o.value).filter(Boolean); };
  const chosen = (sel) => { const d = wf.document.createElement('div'); d.innerHTML = W.brandSelectHtml('x', sel); return d.querySelector('select').value; };
  assert.match(W.brandBadgeHtml('zamzam'), /brand-badge zamzam/); assert.match(W.brandBadgeHtml('zamzam'), /زمزم/);
  assert.deepEqual(opts(''), ['zamzam']); assert.equal(chosen(''), 'zamzam', 'one page → preselected');
  assert.deepEqual(opts('sono'), ['sono', 'zamzam'], 'the saved value stays visible');
  scope = SCOPES.sono; assert.deepEqual(opts(''), ['sono', 'dr_dina']); assert.equal(chosen(''), '', 'two pages → «اختر» as before');
  scope = SCOPES.all; assert.deepEqual(opts(''), ['sono', 'dr_dina', 'zamzam']);
  scope = SCOPES.unknown; assert.deepEqual(opts(''), ['sono', 'dr_dina', 'zamzam']);
  // the filter itself
  const F = wf.SSMPDContentBranch, names = l => l.map(i => i.id);
  for (const [k, want] of Object.entries({ zamzam: ['z1'], sono: ['s1', 'd1', 'n1'], all: ['s1', 'd1', 'n1', 'z1'], mgmt: [], unknown: ['s1', 'd1', 'n1', 'z1'] })) {
    scope = SCOPES[k]; assert.deepEqual(names(F.filter(ITEMS)), want, 'filter ' + k);
  }

  // ---- «إدارة المحتوى» (real render-review.js) through the wrapped SSMPDDb.listContentItems ----
  const dom = new JSDOM('<div id="view-container"></div>', { runScripts: 'outside-only', url: 'https://example.test' }), w = dom.window;
  w.alert = () => {}; w.confirm = () => true; w.SSMPDI18n = { textHtml: s => s, text: s => s, html: s => s }; w.SSMPDAuth = { currentAdmin: { id: 'reviewer', role: 'approver' } };
  w.SSMPDWorkflow = { STAGES: ['initial_approval', 'in_design', 'final_approval', 'ready_to_publish', 'needs_revision'].map(key => ({ key, label: key })), brandBadgeHtml: b => b ? '<span class="brand-badge ' + b + '">' + b + '</span>' : '', specialtyBadgeHtml: () => '', contentFormatDetailsHtml: () => '', contentFormatBadgeHtml: () => '', stageLabel: s => s, itemActionsHtml: () => '', metaLinksSectionHtml: () => '', brandSelectHtml: () => '<select id="rv-brand"></select>', specialtySelectHtml: () => '<select id="rv-specialty"></select>', wireItemActions: () => {}, wireMetaLinksSection: () => {}, draftSubmissionHtml: () => '', wireDraftSubmission: () => {}, openPublishedPostOptions: () => {}, missingDesign: () => false, noDesignNoticeHtml: () => '' };
  w.SSMPDComments = { computeCommentStats: () => ({}), commentButtonHtml: () => '', render: () => {} };
  w.SSMPDDb = { listContentItems: async () => ITEMS.map(i => ({ ...i })), getContentItem: async () => null, listAdminsBasic: async () => [], listAllComments: async () => [], listMyCommentReads: async () => [], listDesignersAll: async () => [], getAppSettings: async () => null, logActivity: async () => {}, latestClaudeDesignRequest: async () => null };
  w.SSMPDDrive = {}; w.SSMPDDesignStudio = { open: () => {}, mount: () => {} }; w.SSMPDPublicationPreview = { mount: () => {} }; w.SSMPDWebsite = { mountAction: () => {} }; w.SSMPDCarouselContent = { designNote: () => '', itemHtml: () => '' }; w.SSMPDRenderProduction = { renderVideoJobSection: () => {} };
  w.SSMPDBranchScope = { ZAMZAM: ZZ, current: () => scope };
  w.eval(src('finance/days-cards.js')); w.eval(src('content/render-review.js'));
  w.eval(src('content/content-branch-scope.js'));  // loaded after db.js and the screens (index order: after branch-scope.js)
  const d = w.document, vc = d.getElementById('view-container');
  // whatever view «إدارة المحتوى» opens in (day cards by default), every item is an element with data-id
  const cards = () => [...new Set([...vc.querySelectorAll('[data-id]')].map(c => c.getAttribute('data-id')))].filter(x => ['s1', 'd1', 'n1', 'z1'].includes(x)).sort();
  const show = async (k) => { scope = SCOPES[k]; vc.innerHTML = ''; await w.SSMPDRenderReview.render(vc); await tick(); await tick(); };

  await show('zamzam');
  assert.deepEqual(cards(), ['z1'], 'Zamzam: only the Zamzam item (owner screenshot: Sono items must not show)');
  const note = d.querySelector('[data-czz-note]'); assert(note, 'the Zamzam line'); assert.match(note.textContent, /صفحة زمزم على فيسبوك وإنستجرام لسه مش متوصلة/);
  assert.equal(d.querySelectorAll('[data-czz-note]').length, 1, 'one line only');
  await show('sono');
  assert.deepEqual(cards(), ['d1', 'n1', 's1'], 'Sono: Sono + Dr. Dina + untagged, as before');
  assert.equal(d.querySelector('[data-czz-note]'), null);
  await show('all'); assert.deepEqual(cards(), ['d1', 'n1', 's1', 'z1']); assert.equal(d.querySelector('[data-czz-note]'), null);
  await show('unknown'); assert.deepEqual(cards(), ['d1', 'n1', 's1', 'z1'], 'context not loaded → unchanged');
  await show('mgmt'); assert.deepEqual(cards(), [], 'a branch with no page → nothing');
  // Zamzam with no item at all → the line still explains the empty board
  await show('zamzam'); assert(d.querySelector('[data-czz-note]'));
  // the kanban view too, and the line survives the screen's own redraw
  vc.querySelector('[data-rv-mode="kanban"]').click(); await tick(); await tick();
  assert.deepEqual(cards(), ['z1'], 'kanban: Zamzam only'); assert.equal(vc.querySelectorAll(':scope > [data-czz-note]').length, 1, 'line still on top after the redraw');

  // ---- تاب النشر card (real render-publish.js renderCard) + the lock ----
  const pd = new JSDOM('<div id="out"></div>', { runScripts: 'outside-only', url: 'https://example.test' }), pw = pd.window;
  pw.SSMPDI18n = { textHtml: s => s }; scope = SCOPES.all;
  pw.SSMPDBranchScope = { ZAMZAM: ZZ, current: () => scope };
  pw.eval(src('workflow.js'));
  pw.SSMPDWorkflow = Object.assign({}, pw.SSMPDWorkflow, { canEditItem: () => true, missingDesign: () => false });
  pw.SSMPDComments = {}; pw.SSMPDAuth = { currentAdmin: { id: 'pm', role: 'page_manager' } }; pw.SSMPDRoles = { hasRole: () => false };
  pw.SSMPDTikTokPanel = { html: () => '' }; pw.SSMPDScheduleHistory = { sectionHtml: () => '' };
  pw.eval(src('content/render-publish.js').replace('window.SSMPDRenderPublish = { render: render };', 'window.__pub = { card: renderCard };'));
  pw.eval(src('content/content-branch-scope.js'));
  const out = pw.document.getElementById('out');
  const item = { id: 'p1', title: 'مادة', content_format: 'image_post', stage: 'ready_to_publish', design_file_url: 'https://x/d.png', publish_platforms: ['facebook'], created_by: 'pm' };
  out.innerHTML = pw.__pub.card({ ...item, brand: 'zamzam' }, {}, 'ready', null);
  pw.SSMPDContentBranch.lockPublish(out);
  const vis = sel => { const b = out.querySelector(sel); return !!b && !b.hidden; };
  assert.equal(vis('[data-schedule]'), false, 'Zamzam: no «جدولة»'); assert.equal(vis('[data-publish-now]'), false, 'Zamzam: no «نشر السوشيال الآن»');
  assert.match(out.querySelector('[data-czz-pub]').textContent, /صفحة زمزم لسه مش متوصلة/);
  assert.equal(out.querySelectorAll('[data-czz-pub]').length, 1);
  // switch the card's page to سونو → both buttons come back
  const sel = out.querySelector('#pb-brand-p1'); sel.value = 'sono'; pw.SSMPDContentBranch.lockPublish(out);
  assert.equal(vis('[data-schedule]'), true); assert.equal(vis('[data-publish-now]'), true); assert.equal(out.querySelector('[data-czz-pub]'), null);
  // a Sono card: unchanged
  out.innerHTML = pw.__pub.card({ ...item, brand: 'sono' }, {}, 'ready', null); pw.SSMPDContentBranch.lockPublish(out);
  assert.equal(vis('[data-schedule]'), true); assert.equal(vis('[data-publish-now]'), true); assert.equal(out.querySelector('[data-czz-pub]'), null);

  console.log('PASS content follows the branch: Zamzam only Zamzam items + note, Sono unchanged, «كل الفروع» all; page picker per branch; no publishing for Zamzam');
})().catch(e => { console.error(e); process.exit(1); });
