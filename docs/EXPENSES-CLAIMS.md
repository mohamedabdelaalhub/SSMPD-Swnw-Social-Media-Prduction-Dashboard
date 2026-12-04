# «مصروفات ومطالبات» (help 424)

Accounting section `expenses-claims` for the financial manager and super admin (the owner) only. Mockups approved 2026-12-01:
`docs/ui-references/mockups/20261201/ads-claims.html` and `claims-audit.html` (branch `claude/mockups-20261130`). Screens:
`docs/ui-references/screens/20261201-expenses-claims/`.

## Pieces
| Piece | File |
|---|---|
| DB (raw rows, classification, batches, claims audit, outbox, screen API) | `supabase/migrations/20261201150000_finance_expenses_claims.sql` (+ rollback) |
| Hourly cron + vault secret (separate, needs the owner's approval of the secret) | `supabase/migrations/20261201150100_finance_expenses_claims_cron.sql` (+ rollback) |
| Sheet sync + write-back | `supabase/functions/ec-sync/` (uses the existing `ADS_EXPENSES_BRIDGE_URL` / `ADS_EXPENSES_BRIDGE_TOKEN`) |
| Sheet bridge (read the claim tabs, `doPost` with two idempotent writes) | `apps-script/ads-expenses-bridge.gs` |
| Screen | `assets/js/finance-expenses-claims.js`, `assets/css/finance-expenses-claims.css` |
| Tests | `tests/expenses-claims-dom.cjs`, `tests/ec-sync-normalize.cjs`, `tests/finance-expenses-claims-live-rollback.sql` |

## Apply order (main chat)
1. Dry-run `tests/finance-expenses-claims-live-rollback.sql` (rolls back; prints two tables, every `ok` must be true).
2. Apply `20261201150000`. Deploy `ec-sync`. The screen works from «↻ تحديث الآن» right away (read only).
3. After the owner approves the vault secret: check the `net.http_post` URL in `20261201150100` against the other live crons, apply it.
4. Writing to the sheet: the owner redeploys the bridge (steps below). Until then the outbox waits and the screen shows «لسه ما اتكتبش في الفايل».

## Raw-row contract (shared by PR2 «إضافة سحبة من رسالة» and PR3 e-mails)
`clinic_finance.ec_source_rows(source sheet|gmail|message, tab tx|oe|claims|claim_lines, row_key, match_key, payload)`.
`row_key` never contains the card's last 4 digits. `match_key` = `date|amount|OPERATION_CODE` stops the same charge being posted twice
from two sources (the later one is shown as a duplicate and never posted). Payload fields: see `supabase/functions/ec-sync/normalize.ts`.

## The «تفاصيل المطالبات» tab (to be filled by the e-mail chat)
One row per case, header row exactly:
`المنصة | رقم المطالبة | شهر المطالبة | الدكتور | اسم المريض (زي الفاتورة) | تاريخ الزيارة | الخدمة | سعر الخدمة (جم) | حالة الزيارة | النسبة % | العمولة (جم) | ملف المصدر | رقم السطر في الفاتورة`
Dates `yyyy-MM-dd`, month `yyyy-MM`, numbers Latin without «جم», «حالة الزيارة» = «ناجحة» or «لم تتم» (commission 0). No phones.
`رقم المطالبة` must match «مطالبات المنصات». The dashboard never writes to this tab.

## Known limits (reported to main chat)
* The existing period audit posts `ours − agreed` to 4122 at once (owner decision 2026-11-26), so the disputed part of a claim becomes
  «خصم مراجعة» income when the green part is paid. If the platform later wins the dispute it needs a new decision.
* `month_end_lines` (ours) and the doctor-fee platform cut count every platform كشف; the owner's first-visit rule is applied only to
  what we pay in this screen.
* Before 2026-12-06 nothing is posted; Mohamed's 3312 opening balance goes through the accountant's general opening.

## Owner steps — نشر الجسر الجديد (مرة واحدة، من الموبايل أو الكمبيوتر)
1. افتح مشروع Apps Script بتاع «جسر مصروفات الإعلانات» (نفس اللي اتنشر قبل كده).
2. امسح الكود اللي في `Code.gs` بتاع المشروع ده، والزق محتوى الملف `apps-script/ads-expenses-bridge.gs` كله.
3. دوس «Deploy» ← «Manage deployments» ← القلم جنب النشر الحالي ← «Version: New version» ← «Deploy». الرابط مش هيتغيّر.
4. لو جوجل طلب صلاحية «تعديل» على الفايل، وافق من نفس الحساب.
5. خلاص. أول ما الشاشة تكتب سطر في الفايل، الجملة «الكتابة في الفايل لسه ما اتفعّلتش» هتختفي.

لو الكتابة رجعت «unauthorized» يبقى خاصية `ADS_BRIDGE_TOKEN` مش متظبطة في المشروع. ده سر، ومحتاج موافقة المالك في الشات الرئيسي قبل أي حاجة.

## PR2 — «إضافة سحبة من رسالة»
| Piece | File |
|---|---|
| DB (captures kept forever, private bucket, retention, duplicate guard, screen API) | `supabase/migrations/20261201160000_finance_expenses_messages.sql` (+ rollback) |
| Read the message (Claude Haiku 5.5, vision for a picture), store the original, «عرض الأصل» | `supabase/functions/ec-message/` + `_shared/llm.ts` (`images`) |
| Retention cleanup (hourly with the sync) | `supabase/functions/ec-sync/index.ts` → `ec_message_due_cleanup` / `ec_message_mark_deleted` |
| Shortcut in «⚡ إجراءات سريعة» (owner / super admin / financial manager) | `assets/js/reception-drawer.js` (`ecmsg`) |
| Tests | `tests/expenses-claims-dom.cjs` (PR2 part), `tests/ec-message-edge.cjs`, `tests/finance-expenses-messages-live-rollback.sql` |

Apply after PR1: dry-run `tests/finance-expenses-messages-live-rollback.sql`, apply `20261201160000`, deploy `ec-message` and the updated `ec-sync`.
`ec-message` needs `ANTHROPIC_API_KEY` (already used by other functions); no new secret. Model override: `CLAUDE_MODEL_EC_MESSAGE`.
Kept forever per capture: every field read, the full raw text / OCR, who saved it and when, the original's SHA-256 and when it was deleted.
The original (text file or picture) lives in the private bucket `ec-message-originals` (no storage policy: service role only) until
`ec_settings.message_retention_days` (180 by default, super admin changes it). Drafts never saved are removed after 2 days.
The SQL rollback leaves this bucket in place, empty: the server refuses direct deletes on storage tables (`storage.protect_delete`), so the bucket is removed with the Storage API if needed.

## PR3 — «الإيميلات المربوطة» (read only)
| Piece | File |
|---|---|
| DB (2 mailboxes + sender filters, OAuth nonces, kept mails, vault tokens, screen API) | `supabase/migrations/20261201170000_finance_expenses_gmail.sql` (+ rollback) |
| Link (owner) / Google callback / «اقرا دلوقتي» | `supabase/functions/ec-gmail/` |
| The reader (sender-only query, text, PDF invoice → Claude Haiku 5.5, raw rows) | `supabase/functions/_shared/ec-gmail.ts` (also called hourly by `ec-sync`) |
| Tests | `tests/expenses-claims-dom.cjs` (PR3 part), `tests/ec-gmail-edge.cjs`, `tests/finance-expenses-gmail-live-rollback.sql` |

* Scope `gmail.readonly` only — the code never calls modify / trash / send. Only the account's senders are queried, and each mail's From is
  checked again. Personal: Meta + Google Ads / Payments receipts. Centre: the booking platforms. Up to 10 new mails per mailbox per run.
* The refresh token is stored only in the vault (`swnw_ec_gmail_<account id>`); «افصل» deletes it. Kept per mail: message-id, sender,
  subject, date, plain text (≤ 60,000 chars, no attachments), what was extracted, link to Gmail. A PDF invoice ≤ 3 MB of a platform is
  sent to Claude to read the cases and is not stored.
* The super admin (owner) sees both mailboxes; the financial manager only the centre's. Linking / senders / pause / unlink: super admin.

### New secrets (owner approval at apply time)
`GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET` on the edge functions (`ec-gmail`, `ec-sync`). Optional `DASHBOARD_URL`.

### Owner steps — عمل مفتاح جوجل (مرة واحدة، من حساب المركز)
1. افتح console.cloud.google.com بحساب المركز ← اعمل Project جديد باسم «Swnw Dashboard Mail».
2. «APIs & Services» ← «Library» ← دوّر على «Gmail API» ← «Enable».
3. «OAuth consent screen»: النوع External، اسم التطبيق «Swnw Dashboard»، إيميل الدعم إيميل المركز. في «Scopes» ضيف `gmail.readonly` بس. في «Test users» ضيف إيميلك وإيميل المركز.
4. بعد ما تخلص دوس «Publish app» (In production)؛ جوجل هيقول إن التطبيق مش متراجع — ده عادي لاستخدامنا إحنا بس. لو سبته «Testing» الربط هيقف كل 7 أيام.
5. «Credentials» ← «Create credentials» ← «OAuth client ID» ← النوع «Web application». في «Authorized redirect URIs» حط صفحة الداشبورد نفسها:
   `https://dashboard.swnwclinics.com/`
6. هيطلعلك Client ID و Client secret — ما تبعتهمش في أي شات. افتح الداشبورد ← الحسابات ← «مصروفات ومطالبات» ← «الإيميلات المربوطة» ← «⚙ إعداد ربط جوجل» والصقهم هناك ← «احفظ في الخزنة» (بيتحفظوا في خزنة السيرفر ومحدش يقدر يشوفهم تاني).
7. بعدها دوس «اربط» لكل إيميل، وادخل بنفسك ووافق على «قراية الإيميل» — جوجل بيرجّعك للداشبورد والربط بيكمل لوحده.

«إعداد ربط جوجل» (`20261205260000_ec_google_client.sql`): `public.ec_google_client` status / set للسوبر أدمن بس (كتابة بس، مفيش قيمة بترجع)، والسرّين في الـvault (`swnw_ec_google_client_id` / `_secret`)؛ `ec_google_client_get` للـservice role بس، والدوال بترجع لمتغيرات البيئة لو الخزنة فاضية. الرجوع من جوجل بيروح لصفحة الداشبورد (مسموح: `https://dashboard.swnwclinics.com/` وصفحة GitHub Pages و`DASHBOARD_URL`)، والصفحة بتبعت الكود لـ`ec-gmail` بالإجراء `finish` وهي داخلة بحساب المالك — فمفيش مسار من غير JWT ولا محتاج `DASHBOARD_URL`.

## PR4 — «التقرير اليومي من الإيميلين» (owner only)
| Piece | File |
|---|---|
| DB (settings on/off + hour, reports archive, owner inbox notice merged into `personal_home_inbox`) | `supabase/migrations/20261201180000_finance_expenses_daily_report.sql` (+ rollback) |
| Generator (last 24 h, no Spam / Promotions / Social, ≤ 1500 chars per mail to Claude Haiku 5.5, only the report stored) | `supabase/functions/_shared/ec-daily-report.ts` |
| Hourly check in Cairo time (`ec-sync`) + «اعمل تقرير النهارده دلوقتي» (`ec-gmail` report_now, super admin) | `ec-sync`, `ec-gmail` |
| Tests | `tests/expenses-claims-dom.cjs` (PR4 part), `tests/ec-daily-report-edge.cjs`, `tests/finance-expenses-daily-report-live-rollback.sql` |

No new secret (uses PR3's Google client and the vault tokens). Model override: `CLAUDE_MODEL_EC_DAILY_REPORT`.
The notice opens the report directly (`app.js` → `SSMPDExpensesClaims.openReport`). Only the super admin sees reports, settings and the notice.
