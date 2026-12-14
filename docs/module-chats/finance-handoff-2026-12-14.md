# Finance chat 4 → next finance chat — handoff 2026-12-14

Reports to Main 9 (`session_01UqVZHWRwgVK6qCQ76CCZ4u`) only; may message Reception 2 (`session_01UqVZHWmjoutBPsckC2ymU4`).
Owner text: Egyptian Arabic only. Apply / merge only on the owner's exact words, typed in the main chat. Live reads = `-- READ-ONLY` scripts sent to Main.
Previous handoff (chat 3): docs/module-chats/finance-handoff-2026-12-10c.md — its live-test lessons still apply.

## DONE (applied + merged)
- #1443 exceptional discount + doctor waiver (20261214170000)
- #1447 waiver follow-up (20261214220000)
- #1448 spend approval >1000 (20261214230000). Owner: a rejected pharmacy drawer purchase is booked to «صيدليات خارجية» (Dr 1131 / Cr 2111). Main ran the post-apply smoke: 6/6.
- #1449 business date (20261214240000). Existing entries are NOT re-dated.

## WAITING
- **#1442 pre-service holds** (20261214180000, branch claude/prepay-refund-quick)
  - head 63dc3dec; migration 0c752590; rollback e6d3d782; live test bd920eee
  - The live test now uses THROWAWAY reception + FM accounts. Main is re-running it, then asks the owner for «طبّق ودمج 1442».
  - It has no anchored patches, so applying it after 1447/1448/1449 is safe.
- **#1450 rollback LIFO order guards** (rollback files only, head e16da32a). Needs CI + owner words. Until then: roll back newest first, 1449 → 1448 → 1447 → 1443.
- **Waiver stacking follow-up** (20261214250000_doctor_waiver_stacking, branch claude/doctor-waiver-stacking). Being built by a sub-agent of chat 4 when this was written.
  - Owner correction: under a permanent waiver the centre must never keep the doctor's share.
  - Rules:
    - other discount → the waiver stacks, the other discount is borne by the centre, the doctor's share is computed on gross, the patient is floored at the supplies cost;
    - insurance → the patient-paid part only, the insurer part's fee goes to the doctor (PENDING owner OK);
    - packages → no waiver, normal fee (PENDING owner OK);
    - supplies are never waived.
  - Verify the PR, md5s and body equality, then send to Main for the live dry-run.
- **#1446 option Y** (R2): draft until R2 reports.

## Follow-ups / watch
- Pharmacy approve/reject on live: Main runs smoke queries 5/6 (md5 cd44bb9e) after the first real case. Main has a cheap probe query.
- Weekly read-only watch: finance doctor_accrual entries landing on or before doctor_settled_through. The doctor_accruals.entry_id column is unverified.
- **P2a** (doctor_day, metric_actual, targets, staff_productivity, referral_efficiency on business_date): waits for the owner's go; Main is explaining it to him.
- **P2b** (receivables reports): owner says leave as is.
- Optional: move the unpaid-reason window to «إنهاء» after option Y.

## Tools / tips
- PGlite module: NODE_PATH=/tmp/claude-0/s/829959145489/scratchpad/spend1000/nm/node_modules (this session only; reinstall elsewhere).
- Playwright: PLAYWRIGHT_BROWSERS_PATH pointing at a folder with chromium_headless_shell-1194 symlinked to /opt/pw-browsers/chromium_headless_shell-1243.
- The UI tests need index.html rebuilt locally (`node scripts/build-index.mjs`). Never commit the generated files.
- Live tests:
  - never use session_replication_role (the live role is not a superuser);
  - never depend on live people being free: use throwaway auth.users + admins + members;
  - read ids before `set local role authenticated`.

## Update — waiver stacking stopped (no code)
Code findings:
- **Execution fee:** fee = (net − platform cut − referral cut − actual included supplies if agreement.deduct_material_cost) × fee_rate%. The #1443/#1447 share does not deduct supplies, so it overstates the waiver for those agreements.
- **Insurance:** a waiver via orders.discount lowers the insurer claim. payer_quote and RCM reset discount to 0, and RCM can convert a cash line into a claim after the service.
- **Other discount:** 8 paths set orders.discount outright (booking / visit-wide / staff / Vezeeta / discount requests), so stacking needs one generic BEFORE UPDATE OF discount trigger.

Proposed to Main, awaiting the owner:
- R1: supplies estimate = BOM × current item cost.
- R2: insurance lines get option (c): no patient waiver, the doctor is paid his normal fee.
- R3: generic trigger; offer lines share on the offer price.
- R5: packages get the normal fee.

Plan:
- PR-A: R5 + R2c + supplies-aware share (R1).
- PR-B: stacking after the owner OKs R3.

## Update — P2a approved (owner «في 5 خلي كله بنفس الطريقة»)
- P2a is being built as migration 20261214260000_business_date_reports_p2a.sql on branch claude/business-date-reports-p2a, by a chat-4 sub-agent.
- Prefix 20261214250000 is kept free for the waiver PR-A.
- P2b (receivables) stays as is.
- Waiver PR-A / PR-B are still waiting on the owner's answers, relayed by Main.

## Update — P2a PR #1452 sent to Main
- PR #1452, head 6d779b54.
- md5s: migration 2b20a088, rollback d00f7c7b, live test b85ed9c8 (17 checks), 240000 rollback guard 7bcbc338.
- Open owner points:
  - per-person collections in staff productivity moved to the work day — OK?
  - the reports UI still defaults to the calendar date.
- Not moved (listed in the PR): the non-revenue parts of daily_flash, no-show/slots/waiting/sources, lead_response, the doctor split of account_breakdown 5111, marketing.
