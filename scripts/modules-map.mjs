// «خريطة الموديولات» — step 0 of the modules-folders plan (owner approved 2026-12-04: «موافق» on the map only;
// moving files waits for a separate owner order). Nothing is moved: this only says which module each
// assets/js file belongs to, so a later move (one module per PR) has an exact, reviewable list.
//
//   node scripts/modules-map.mjs            print the map (markdown) for the files on disk
//   node scripts/modules-map.mjs --summary  module -> file count only
//
// Rules are checked in order; the first match wins. A file that matches no rule is "shared" (left where it is).
// A new file never needs to be added anywhere: its name decides its module (no list to keep in sync → no conflicts).
import { readdirSync } from 'node:fs';
import { join } from 'node:path';

export const MODULES = [
  ['hospital', 'خدمات المستشفى', /^(housekeeping|laundry|mortuary|security|shell|kit|notices|operations)\.js$/],
  ['inventory', 'المخزن', /^(inventory-|render-inventory\.js$|pharmacy-buy\.js$|medicines-pricing\.js$|performer-supplies\.js$)/],
  ['leads', 'الليدز', /^(leads-|render-leads\.js$|portal-booking-requests\.js$)/],
  ['contracts', 'العقود والأسعار', /^(contract-|contracting-|doctor-contracts-|render-contracting-entities\.js$|render-org-legal\.js$|legal-docs\.js$|partner-portal\.js$|price-|center-master-review\.js$)/],
  ['today', 'شاشة اليوم', /^(today-|daily-clinics\.js$|ops-panels\.js$)/],
  ['finance', 'الحسابات', /^(finance-|accounting-|account-|accountant-|accounts-|treasury-|main-treasury-count\.js$|ledger-editor\.js$|month-end-accounts\.js$|tax-status\.js$|payment-proof\.js$|receipt-check\.js$|multi-payment-note\.js$|fix-visit-money\.js$|collect-visit\.js$|count-check\.js$|drawer-requests\.js$|booking-cash-view\.js$|render-accounting\.js$|entity-claims|insurance-|days-cards\.js$|business-day\.js$|partner-accounts\.js$)/],
  ['reception', 'الاستقبال', /^(reception-|booking-actions\.js$|auto-booking-requests\.js$|render-bookings\.js$|multi-service-pick\.js$|service-|duplicate-service\.js$|fix-visit\.js$|patient-invoice-print\.js$|queue-display\.js$|queue-room\.js$|my-turn\.js$|masa-|peer-handover\.js$|arrival-collect\.js$)/],
  ['hr', 'الموارد البشرية', /^(hr-|employee-|staff-profile\.js$|staff-assistant\.js$|job-duties|training-|workforce-prices\.js$|render-staffkpi\.js$|render-mykpi\.js$|render-performance\.js$|my-contract\.js$|learning-brief\.js$|schedule-history\.js$|weekly-plan\.js$)/],
  ['patients', 'المرضى والدكاترة والتمريض', /^(patient|render-patients\.js$|render-patient-verification\.js$|portal-visibility-controls\.js$|nursing-|nurse-performer\.js$|clinical-drafts\.js$|child-assessment-forms\.js$|psychology-workspace\.js$|nutrition-view\.js$|lab-link-review\.js$|doctor-grades\.js$|doctor-schedule\.js$|render-clinic-info\.js$)/],
  ['content', 'إنتاج المحتوى والتصميم والنشر', /^(render-(production|review|design|publish|archive|comments|metaads|mediabuyer|adsroi|tasks)\.js$|comment|design-|content-|carousel-content\.js$|before-after-content\.js$|dina-content\.js$|doctor-content\.js$|doctor-template-map\.js$|publication-|reel-cover\.js$|video-|studio-storyboard\.js$|ai-clips\.js$|tiktok-|media-thumbs\.js$|website-|digital-team|sono-ai-assist\.js$|file-name-check-badges\.js$|task-)/],
  ['management', 'الإدارة والتقارير', /^(business-intelligence|indicator-reports\.js$|render-reports\.js$|administrative-assistant|admin-workspace\.js$|management-navigation\.js$|staff-targets\.js$|doctor-day(-followups|-care)?\.js$|doctor-account\.js$)/],
];
export const SHARED = ['shared', 'مشترك (يفضل مكانه)'];

// Files a module rule would match but that stay shared at the top level, because something outside the dashboard
// loads them by this exact path (owner/main chat 2026-12-04): moving them would need a separate redeploy.
//   publication-text.js — imported by the Supabase edge function meta-publish-process (../../../assets/js/…).
//   nutrition-view.js   — loaded by the patient portal (../assets/js/…) and packaged by build-patient-portal.mjs.
export const KEEP_SHARED = new Set(['publication-text.js', 'nutrition-view.js']);

export function moduleOf(file) {
  if (KEEP_SHARED.has(file)) return SHARED[0];
  for (const [key, , re] of MODULES) if (re.test(file)) return key;
  return SHARED[0];
}

export function buildMap(files) {
  const map = new Map([...MODULES.map(m => [m[0], []]), [SHARED[0], []]]);
  for (const f of [...files].sort()) map.get(moduleOf(f)).push(f);
  return map;
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const dir = join(new URL('..', import.meta.url).pathname, 'assets', 'js');
  // Files already moved into a module folder (assets/js/<module>/) are listed by name like the rest.
  const rel = readdirSync(dir, { recursive: true }).filter(f => f.endsWith('.js'));
  const where = new Map(rel.map(r => [r.split('/').pop(), r]));
  const files = [...where.keys()];
  const map = buildMap(files);
  const label = k => (MODULES.find(m => m[0] === k) || SHARED)[1];
  if (process.argv.includes('--summary')) {
    for (const [k, list] of map) console.log(`${k.padEnd(11)} ${String(list.length).padStart(3)}  ${label(k)}`);
    console.log(`total       ${String(files.length).padStart(3)}`);
  } else {
    for (const [k, list] of map) {
      console.log(`\n### ${label(k)} — \`${k}\` (${list.length})\n`);
      console.log(list.map(f => '`' + where.get(f) + '`').join(' · '));
    }
  }
}
