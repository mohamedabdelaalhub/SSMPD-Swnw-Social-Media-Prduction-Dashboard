# Zamzam build — Step 2: reception label + new inpatient tab (label only)

Owner decision (vision v4 §3 / v5.8 §3): «الاستقبال» renamed to **«خدمات العيادات الخارجية»**; new tab **«خدمات الإقامة الداخلية»**.
Owner approved starting the Zamzam build 2026-12-09. Mockup: `step2-mockup.png` (before / after / new tab).

## A. Rename (label only — nothing removed, no behaviour change)
Current label «الاستقبال والخدمات» (tab key `reception_services` — keep the key) → «خدمات العيادات الخارجية» everywhere the user reads it:
- `assets/js/app.js` tab title map (line ~74) and the user dropdown item (line ~246)
- `assets/js/hr/employee-assistant.js` tabLabel map
- `assets/js/i18n-dictionary.js` (add the new Arabic key → "Outpatient services"; keep the old key)
- `assets/js/dashboard-help.js` paths («الاستقبال والخدمات / الإعدادات») and every help article in `dashboard-help-data.js` that names the screen
- user-facing toasts/titles that name the screen (e.g. `patient-actions.js`, `finance-cash.js` «حسابات الاستقبال والخدمات», `performer-supplies.js` comment is code-only)
- role name «استقبال» (roles.js) is a ROLE, not the screen — unchanged.
Rule 11: grep the whole repo for «الاستقبال والخدمات» and list each hit in the PR (renamed / intentionally kept).

## B. New tab «خدمات الإقامة الداخلية» (placeholder this step)
- New tab key e.g. `inpatient_services`, Zamzam branch.
- Visible this step to `super_admin` + `general_manager` only (until the bed board, step 4).
- Content: title «خدمات الإقامة الداخلية — مستشفى زمزم», one line «الشاشة دي بتتجهز خطوة بخطوة…», and the list of coming parts as plain text (bed board, admission & booking, case file & open account, operations, invoice & discharge, approvals & claims). No buttons except ✕ / back (rule 10).
- Help article for both changes (rule 6), version bump.

## Rules
Cache bump; English digits; ✕/back; DOM test clicks the new tab as the real role in live mode (rule 9); no removal (rule 11); owner-facing text Egyptian Arabic.
