# Module chat — Patients & medical («المرضى والملف الطبي»)

The permanent chat for this module since 2026-12-04, appointed by main chat 7.
- **The owner gets Egyptian Arabic only.**
- **This chat does not:**
  - change its model without the main chat's agreement;
  - write to the live database;
  - merge anything.
- **New owner decision = a NEW file** `docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md` (one «- …» bullet). Never edit `docs/OWNER-DECISIONS.md`: it is generated after merge (owner 2026-12-04, `docs/NO-MERGE-CONFLICTS.md` phase 3).
- **Help article = a NEW file** `assets/help/articles/<id>.json` (edit an existing one in its own file); never commit `assets/js/dashboard-help-data.js` — it is generated (CLAUDE.md rules 6 and 13, `docs/DASHBOARD-HELP.md`).
- **Every permission or data change ships with:**
  - a live-rollback SQL test (`tests/*-live-rollback.sql`);
  - a rule-9 table (button + real role + RPC proven) in the PR body;
  - a «اللي اتشال» section.

## What this chat owns
- `assets/js/patients/`: 20 files, including `render-patients.js`, `patient-profile-ui.js`, `patient-file-look.js`, `patient360.js`, `portal-visibility-controls.js`, `render-patient-verification.js`, `clinical-drafts.js`, `child-assessment-forms.js`, `psychology-workspace.js` and the nursing files. See `docs/MODULES-MAP.md`.
- `assets/js/icd11-picker.js` and `assets/data/icd11-mms-2026-01.json`: ICD-11.
- **Medical forms:**
  - prescriptions, lab requests and radiology requests (`patient_prescriptions`, `patient_lab_requests`, `patient_radiology_requests`);
  - medical reports, echo, dental, physio and nutrition.
- **Patient archive:** `patients`, `patient_files`, `archive_access_log`, plus the `patient-files-*` edge functions.
- **Patient portal:**
  - the `patient-portal/` app;
  - the `patient-portal-*` and `patient-verification-*` edge functions;
  - `patient_account_access` and `patient_identity_verifications` (the portal foundation, setup.sql section 52).

## What's live (2026-12-04)
| Item | PR | Status |
|---|---|---|
| ICD-11 code on the diagnosis field of «روشتة» / «طلب تحاليل» / «طلب أشعة» | #1098 | Merged and applied. Migration `20261204120000_icd11_diagnosis_code` |
| A referred doctor writes روشتة / تحاليل / أشعة for his own patients | #1099 | Merged and applied. Migration `20261204235000_doctor_requests_own_patients` |

### ICD-11 — how it works
- **Data:** a static file built from the WHO «SimpleTabulation» Arabic file (ICD-11 MMS 2026-01, CC BY-ND 3.0 IGO). Titles are unchanged; only the depth dashes are stripped.
  - 18,505 codes. Chapter X (extension codes) is left out.
  - 810 codes have no Arabic title and show in English.
  - 2.4 MB raw, about 400 KB gzip, fetched once on first focus.
- **Search:**
  - runs in the browser, so nothing the doctor types leaves the device;
  - matches Arabic ignoring hamza, tashkeel and ة/ه, and drops a leading «ال»;
  - also matches English, a code prefix, and Arabic digits.
- **Saving:**
  - `diagnosis` (free text, always allowed and still printed) plus `diagnosis_icd_code` and `diagnosis_icd_release`;
  - the CHECK requires a code to match `^[0-9A-Z]{4}(\.[0-9A-Z]{1,2})?$` and to carry a release;
  - an emptied diagnosis saves no code.
- **Prints:** «CODE · text» on the prescription, «(ICD-11: CODE)» on lab and radiology.
- **Yearly update (January):**
  1. download `https://icdcdn.who.int/static/releasefiles/<release>/SimpleTabulation-ICD-11-MMS-ar.zip`; the network allows `icd.who.int` and `icdcdn.who.int` on the swnw-hub environment;
  2. run `python3 -I scripts/build-icd11-data.py <txt> <release>`;
  3. point `RELEASE`/`DATA_URL` in `icd11-picker.js` at the new file.

  Old rows keep their release.

### Doctor writes for his own patients — how it works
- PERMISSIVE policies `assigned doctor insert` and `assigned doctor update` on the 3 tables, using `public.is_assigned_doctor_for_patient(patient_id)`.
- That function means a **pending** `patient_doctor_assignments` row to `my_admin_id()`, active admins only. When the referral closes, write access stops.
- **What stays blocked for the doctor:**
  - deleting a request;
  - uploading documents;
  - reading other patients' files.

  The `patients` and `patient_files` RLS only show assigned patients.
- **UI:** `isDoctorOnly()` sees «+ إنشاء جديد» on روشتة, تحاليل and أشعة. «رفع مستند» and «حذف» stay archive-only.

## Owner decisions (2026-12-04, do not ask again)
- ICD-11 suggests and the doctor accepts or edits. Free text always stays allowed. («لما الطبيب يكتب جزء من التشخيص يكمله والدكتور يقول تمام ولا يعدل فيه»)
- No WHO access to our server, no cost, and the chat does the build: a local copy, with search in the browser.
- «عايز الدكتور يكتب لمرضاه هو بس»: **no doctor gets `has_archive_access`**. Writes are scoped to referred patients only.

## Traps
- **"Doctor" on this dashboard means `admins.has_archive_view_only = true`, not a role.**
  - That is what `isDoctorOnly()`, `list_active_sono_doctors()` and the read policies use.
  - `role = 'sono_doctor'` exists but is not the gate.
  - Live, no doctor has `has_archive_access` (found in the #1098 dry-run).
- `has_archive_access` opens the **whole** archive: every patient's file, upload and delete. Never grant it to give a doctor a single ability. Add a scoped policy instead.
- `is_assigned_doctor_for_patient` only counts **pending** referrals.
- `setup.sql` already had `prescriptions write/update` with the assigned doctor. Lab and radiology did not until #1099.
- Every save of the 3 forms sends `diagnosis_icd_code` and `diagnosis_icd_release`. The UI must never be released ahead of that migration.
- **Release mechanics:**
  - Do not touch existing `?v=` or the help `version`; a new script gets `?v=1` and `stamp-versions` fixes it after merge.
  - New script/stylesheet (since 2026-12-07): add ONE file `assets/index/<file name>.json` with `src` and `after` — never edit `index.html` or `tests/index-assets.txt` (generated; `docs/NO-MERGE-CONFLICTS.md` phase 4).
  - New files go inside `assets/js/patients/` (`tests/modules-map.cjs`).
- Migration timestamps collide across parallel PRs. Check `main` and every open PR before naming one: `20261204130000` was taken.
- Fixture reads in a live-rollback test run as postgres (`reset role`), because `authenticated` lacks USAGE on some schemas.
- No patient names or phones in the repo, PRs, tests or mockups. Use the file number only.

## Tests
| Test | Covers |
|---|---|
| `tests/icd11-diagnosis-dom.cjs` (ci:fast) | Real modules plus the real WHO file, as a doctor: search, pick, chip, «تغيير», free text, ✕, keyboard, edit, prints |
| `tests/icd11-diagnosis-sql.cjs` (ci:fast) | PGlite: columns, CHECK, re-run, rollback |
| `tests/icd11-diagnosis-live-rollback.sql` | Live dry-run on the 3 tables with 5A11 and null, plus CHECK refusals |
| `tests/doctor-requests-own-patients-dom.cjs` (ci:fast) | Doctor: create and edit, no upload or delete, ✕. Archive user unchanged. Reception sees no buttons |
| `tests/doctor-requests-own-patients-sql.cjs` (ci:fast) | PGlite: assigned vs other patient, no delete, no foreign read, closed referral, rollback |
| `tests/doctor-requests-own-patients-live-rollback.sql` | Real referred doctor on live |
| Existing | `patient-file-look`, `patient-profile-ui`, `patient-profile-browser`, `archive-*`, `child-assessment-*`, `psychology-*`, `patient360-*`, `head-nursing-review`, `test/smoke.js` |

## Open items
- ICD-11 is only on روشتة, طلب تحاليل and طلب أشعة. Physio, echo, dental and nutrition were mentioned in the concept as «بعد موافقتك», but the owner has not asked yet.
- `patient_medical_reports.body_text` has no structured diagnosis field.
- The edit buttons on lab and radiology requests are shown to any role that can open the file. The server refuses non-writers, so this is not new to #1099, but under rule 9 they could be hidden. Not done: needs an owner decision.
- Patient portal: setup.sql section 52 is marked "not yet live" in CLAUDE.md. Verify its status before any portal work.
