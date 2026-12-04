// ci:fast
// The quick CI job used to list its tests by hand in .github/workflows/tests.yml; every PR appended a line there and
// parallel PRs conflicted. Now a test joins the quick job by starting with the line `// ci:fast` (scripts/run-fast-tests.mjs).
// This guard keeps every test that was in the old hand-kept list (2026-12-02) in the quick job, so none is dropped by
// accident (owner rule 11). It is a frozen baseline: new fast tests do NOT go here, they only add the first line.
const fs = require('fs'), path = require('path'), assert = require('assert');
const BASELINE = [
  'tests/action-destinations-dom.cjs',
  'tests/approval-instant-refresh-dom.cjs',
  'tests/approvals-banner-dom.cjs',
  'tests/arrive-overlap-dom.cjs',
  'tests/arrive-overlap-sql.cjs',
  'tests/assistant-answer-edge.cjs',
  'tests/auto-ref-dom.cjs',
  'tests/booking-actions-alerts-dom.cjs',
  'tests/booking-actions-dom.cjs',
  'tests/booking-actions-sql.cjs',
  'tests/collect-open-shift-only-dom.cjs',
  'tests/collect-review-credit-dom.cjs',
  'tests/collect-visit-split-sql.cjs',
  'tests/count-check-above-handover.cjs',
  'tests/credit-use-dom.cjs',
  'tests/day-movements-void-credit-dom.cjs',
  'tests/day-movements-void-credit-sql.cjs',
  'tests/digital-agent-conversations.cjs',
  'tests/digital-agent-edge-syntax.cjs',
  'tests/digital-chat-edge-syntax.cjs',
  'tests/digital-chat-safe-retry.cjs',
  'tests/digital-team-communications.cjs',
  'tests/digital-team-messenger.cjs',
  'tests/digital-team-navigation.cjs',
  'tests/doctor-grade-sql.cjs',
  'tests/duplicate-service-dom.cjs',
  'tests/duplicate-service-sql.cjs',
  'tests/finance-only-approvals-sql.cjs',
  'tests/finance-only-buttons-dom.cjs',
  'tests/follow-up-visits-sql.cjs',
  'tests/hide-supply-cost-screens-dom.cjs',
  'tests/hide-supply-cost-sql.cjs',
  'tests/index-assets-guard.cjs',
  'tests/inventory-cost-lock-sql.cjs',
  'tests/lab-multi-dom.cjs',
  'tests/leads-edit-visible-dom.cjs',
  'tests/management-navigation.cjs',
  'tests/masa-booking-source-dom.cjs',
  'tests/masa-booking-source-sql.cjs',
  'tests/money-scope-leads-edge.cjs',
  'tests/money-scope-leads-sql.cjs',
  'tests/nurse-performer-dom.cjs',
  'tests/nurse-performer-sql.cjs',
  'tests/patient360-ingest-contract.cjs',
  'tests/patient360-ingest-database.mjs',
  'tests/patient360-navigation.cjs',
  'tests/payer-card-memory-sql.cjs',
  'tests/pharmacy-purchase-dom.cjs',
  'tests/pharmacy-purchase-sql.cjs',
  'tests/receipt-amount-fix-sql.cjs',
  'tests/reception-fixed-price-sql.cjs',
  'tests/sia-task-evidence-review.cjs',
  'tests/specialist-agent-reviews.cjs',
  'tests/staff-assistant-sql.cjs',
  'tests/supplies-billable-dom.cjs',
  'tests/task-file-scan-summary.cjs',
  'tests/team-coordination-edge-syntax.cjs',
  'tests/today-review-inbox-dom.cjs',
  'tests/today-service-later-arrive-dom.cjs',
  'tests/upload-unify-dom.cjs',
  'tests/walkin-extras-dom.cjs',
];
const root = path.join(__dirname, '..');
const unmarked = BASELINE.filter(f => !fs.existsSync(path.join(root, f)) || fs.readFileSync(path.join(root, f), 'utf8').split('\n', 1)[0].trim() !== '// ci:fast');
assert.deepStrictEqual(unmarked, [], 'these tests left the quick CI job (missing or first line is not "// ci:fast"): ' + unmarked.join(', '));
const yml = fs.readFileSync(path.join(root, '.github/workflows/tests.yml'), 'utf8');
assert.ok(yml.includes('node scripts/run-fast-tests.mjs'), 'tests.yml must still run the fast tests');
assert.ok(yml.includes('node scripts/check-js-syntax.mjs'), 'tests.yml must still syntax-check every assets/js file');
console.log('fast-tests-guard: OK (' + BASELINE.length + ' baseline fast tests still marked)');
