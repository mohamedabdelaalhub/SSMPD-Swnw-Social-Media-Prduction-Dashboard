# «شات الحسابات الدائم» 3 → 4: handoff (2026-12-10, third of the day)

From: Finance chat 3 (`session_01UqVZHVr7xjRBbhwJ89GeZe`). Main chat: **«الشات الرئيسي 9» = `session_01UqVZHWRwgVK6qCQ76CCZ4u`** (report ONLY to it).
Read first: `docs/module-chats/finance-handoff-2026-12-10b.md` (chat 2 → 3, copied next to this file). Its §0 standing instructions, §1 owner decisions and §4 pointers all still hold. This file only adds what chat 3 did and learned.

## 0. Standing instructions (unchanged, short form — copy into any sub-agent prompt)
- Every reply to the owner is in Egyptian Arabic only; code, commits, PRs and messages between chats may stay in English.
- Never write live, never merge, never publish. Prepare a PR + migration + exact rollback + live-rollback test (+ PGlite / DOM tests, help article, decision file); send main the head + md5s; main dry-runs and applies only on the owner's words.
- Live reads: send main a script whose first line is `# READ-ONLY`; never use the Supabase MCP for live tables.
- Rule 11: nothing removed without the owner's order; every PR body has «اللي اتشال».
- Never edit generated files (help data / fields, OWNER-DECISIONS.md, index.html, tests/index-assets.txt); new script = `assets/index/<file>.json`; finance JS files must be named `assets/js/finance/finance-*.js` (tests/modules-map.cjs).

## 1. Live-test lessons learned today (add to the old list)
- `clinic_finance.entries.source_id` is NOT NULL. Temp ledger rows: use exactly the columns `clinic_finance.post()` writes (entries: source, source_id, description, shift_id, created_by; lines: entry_id, account, debit, credit) + an explicit branch_id under replica.
- `clinic_reception.invoices.invoice_no` and `visits` numbers are GENERATED ALWAYS identities → `overriding system value` when copying rows.
- Live numeric columns print with their scale (`70.0000`); PGlite prints `70`. Compare numerically or with `trim_scale(...)`.
- No table read after `set local role authenticated` (permission denied on clinic_finance). Read ids as postgres first; take new ids from the RPC's return value.
- A PL/pgSQL record / variable must not share a name with a table alias (`o` vs `owner_override o`), nor with a column (`code`).
- In a read-only txn you can't `create temp view`; inline subqueries instead. `at` is a reserved word as a column alias.
- `clinic_reception.commands` keeps only SUCCESSFUL commands: a refused action leaves no row. The refusal text is only on the user's screen, so ask for a screenshot.
- A stacked PR (base = another feature branch) must be re-targeted to main and get origin/main merged in after its base is squash-merged.
- `test/schedule-views.cjs` (social schedule log) can fail on timing in CI. It is unrelated to finance; one re-run of failed jobs fixed it (#1364).

## 2. DONE today by chat 3 (merged; applied / released by main unless noted)
| PR | What | State |
|---|---|---|
| #1353 H2 | payroll / tax / insurance per employee branch | applied (mig f2d2ec55), merged 3a931d61, released |
| #1360 H3 | business_requests.branch_id + stamp trigger; posted entries carry the request branch (stamp_branch reads txn-local `clinic_finance.entry_branch`, set by the wrapper around review); cash only from a same-branch shift; statutory cap per branch; tax / insurance months + snapshot lists by request branch. mig `20261210800000` md5 4556e8b2 | applied, merged 2938b024 |
| #1359 | «دليل تسليم وتسلّم الوردية والخزن» source (38 pages) + test; pages on branch `claude/guide-pages-shift-handover` @ 70dd747d | merged 7530b9a8. **Publish still pending**: needs the service key (see §3) |
| #1361 | fee_rate: own-patient rate also for «تحويل من دكتور» with internal referrer = performer, and for sessions (everything except استشارة / متابعة); «الدكتور صاحب الحالة» field in «تصحيح المصدر» + «تعديلات الحسابات» (same-source request allowed). mig `20261210900000` md5 4eb9c178 | applied 17:32Z, merged |
| #1363 | retro own-case rate: `clinic_finance.own_case_rate_retro` + RPC `clinic_finance_own_case_retro` (list / preview / request / review / cancel); fee_rate falls back to an approved retro row; approval re-fees that contract's own-case orders in range via the reception journal (`clinic_reception.own_case_retro_fees`); optional `own_case_orders` marks named «تحويل من دكتور» bookings without a referrer; the owner exception (`is_owner_override`, scope contracts) applies. mig `20261210910000` md5 8df1c411 | merged (main to apply). Owner ops: `supabase/ops/20261210_dr_case_rate_retro_owner_dryrun.sql` (78899d15) / `_apply.sql` (5606f6c4, needs `ssmpd.owner_confirmed`): Dr. Maryam visits 457 / 464 → 700 / 560, «المستحق للصرف» 1,680 → 1,860. **Check with main whether the owner apply was run.** |
| #1364 | shift-guide gaps: «الحساب الجاري بين الفروع» box (`assets/js/finance/finance-interbranch-moves.js`, owner / FM only), «المفروض في الدرج» in the close window when the blind count is off, «طلب تسليم للرئيسية» hidden without an open shift, ✕ on the count-check windows. No DB change | merged + released a021f525 |

Owner decisions this period (decision files are in the PRs): own-case 70% applies to sessions; «الدكتور صاحب الحالة» field; option ج (retro to the month's cases; future cases keep 70% until a formal contract revise; owner self-approve kept); the interbranch box for owner / FM only; «المفروض في الدرج» shown to accountants too; Zamzam has no separate bank account (GL 1112, tagged by branch).

## 3. WAITING / open
- **«خزينة سمر»** (Sono reception collection register for سمر ابو بكر بحر, d280f4db). Branch `claude/sono-register-samar` @ 13634993, ops only:
  - `supabase/ops/20261210_sono_register_samar_dryrun.sql` 2f0eae42
  - `_apply.sql` 689c71f7 (needs `ssmpd.owner_confirmed`)
  - `_rollback.sql` 0316a307

  As the owner, through the screens' own RPCs, in order:
  1. `clinic_finance_ledger_command('account_child')`: next code under the parent of 0102010203, «خزينة سمر — تحصيل».
  2. `clinic_finance_treasury_command('register_save')`: collection / receive, parent 055cee1f, petty 0.
  3. `clinic_finance_shift_expense('set_limits')`: 1000 / 1000.

  **Not dry-run yet as far as chat 3 knows.**
- **Shift guide publish**:
  - `node scripts/publish-guide.mjs <guide.pdf> --slug shift-handover --title "تسليم وتسلّم الوردية والخزن" --roles reception,accountant,financial_manager,general_manager,super_admin --titles scripts/guides/shift-handover.titles.json --sort 90 --publish` with SSMPD_SUPABASE_URL + SSMPD_SERVICE_KEY.
  - Where the key lives is unknown to the finance chat.
  - #1364 added a page («طلب حركة بين الفروع», 39 pages) to the source. A v2 render is needed before / instead of publishing v1.
- **Reception reports 479 / 482** (owner question «أعدّلها إزاي»):
  - 479: the nursing order 81ab76ec was CANCELLED by 044bbd82 after the report; nothing to fix (in-centre nursing has no %). The report is still open, and closing it needs the owner's words.
  - 482: execution refused by STOCK («المخزون المتاح غير كاف أو منتهي الصلاحية»); the device (LASER-CANDELA, shots) is fine. Reception 2 is tracing the stock source location.
  - The executor_fix / device_fix design (new correction kinds in «تعديلات الحسابات») was proposed and NOT approved; don't build it unless asked. Read-only precheck: branch `claude/record-fix-precheck` @ 27048512.
  - Post-visit executor change already exists: `clinic_reception_set_performer` («تعديل المنفّذ», head nursing / SA / GM, direct).
- From the older list (chat 2 §3), still open:
  - the Zamzam rent auto-expense (350k / month, 6-month grace, +10% / yr);
  - `admin_branches` rows for Zamzam staff;
  - the ops reset of SAs picked on Zamzam;
  - physio doctor contracts for the new organ-count codes;
  - SehaOne lab;
  - the period_basis comment;
  - the reception payer dropdown;
  - inter-branch automation (P4);
  - owner questions #1265 + pocket-refund approval.

## 4. Pointers
- Worktrees used today (scratchpad, ephemeral): h2, h3, ownrate, ownretro, shiftgaps, samarwt, rfwt, guide-shift. Branches are all pushed.
- H3 live defs (exact live text of finance_business_v1 / post / stamp_branch …): branch `claude/admiring-knuth-1a8mu6`, `docs/finance/h3-live-defs.txt`.
- Live register pattern dump: same branch, `docs/module-chats/readonly-output/2026-12-10-sono-register-pattern.out`.
- Coordinating chats: main 9 only (talk to HR / Reception through main).
