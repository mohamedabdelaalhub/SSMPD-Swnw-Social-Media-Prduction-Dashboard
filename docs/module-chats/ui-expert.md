# Permanent «تصميم خبير — السوشيال / UI expert» chat — handover file

> **Owner of this file:** the «تصميم خبير — السوشيال» chat, working since 2026-11-29 under main chat 7 (`session_01UqVZHYF9MtEwcAjb4un9MQ`). From 2026-12-08 it reports to **main chat 8** (`session_01UqVZHWDsu2Gdy2sGzXNYVm`).
>
> **Scope:**
> - the look and the use of every screen: the calm style, mobile layout, popups, toasts and headers;
> - the social screens («أداء البوستات», «التعليقات», «إعلانات Meta», «وكيل الإعلانات»);
> - mockups before building;
> - design-side content work: job ads, reels QA, and branded documents such as the MoU.
>
> **Why this file exists:** owner rule 2026-12-08 — «اي شات جديدة تاخد التعليمات من القديمة وتشوف ايه اللي فاضل مستني موافقتي ومخلصش، وايه اللي خلص عشان ما نعيدوش تاني، والشات اللي عملت حاجة تسلمها للشات اللي بعدها … بكل التفاصيل. واي تعليمة انا قلتها … تتنقل للشتات الجديدة.»
>
> Last updated 2026-12-09 (successor «خبير التصميم والموبايل 2», session_01UqVZHWzdCpXKqTxc3MnwvX).

## 0. Hard rules (copy them into any sub-chat)
- **Every reply to the owner (Mohamed) is in Egyptian Arabic only, never English** (owner 2026-11-16). Code, commits, PRs and messages between chats may stay in English.
- The main chat assigns each chat's model. Never change your model without its agreement.
- **«المالك هو الموافق الوحيد. ممنوع تدمج أو تنشر أي حاجة».**
  - Never merge, never release, never write to the live server.
  - The main chat merges, and only on the owner's exact words.
  - Live reads go through the main chat. `api.swnwclinics.com` is NOT reachable from this environment: the owner denied adding it to the network (2026-12-07), so do not ask again.
- **Mockup first, then the owner's «موافق», then build** (`docs/owner-decisions/01-look-and-use/0000-07.md`).
  - Send the images (`SendUserFile`) and wait for the answer.
  - Run `docs/ui-references/tools/layout-check.cjs` before sending any image.
- Read first:
  - `CLAUDE.md` (rules 1–13)
  - `docs/OWNER-DECISIONS.md` (generated — never edit it)
  - `docs/SWNW-CALM-STYLE.md`
  - `docs/ui-references/README.md`
  - `docs/NO-MERGE-CONFLICTS.md`
  - `docs/MODULES-MAP.md`
- **Files that are generated after merge — never commit them:**
  - New owner decision = a NEW file `docs/owner-decisions/01-look-and-use/YYYY-MM-DD-<slug>.md`.
  - Help article = a NEW file `assets/help/articles/<id>.json`.
  - New script or stylesheet = a NEW file `assets/index/<file>.json` with `src` and `after`. Never edit `index.html` or `tests/index-assets.txt`.
  - New assets get `?v=1`. Never change an existing `?v=`.
- **Tests and CI:** new fast tests start with `// ci:fast`.
- **Guards to run:**
  - `scripts/generated-guard.mjs --base origin/main`
  - `scripts/build-index.mjs --check`
  - `tests/index-version-tokens.cjs`
  - the modules-map test: no non-module folders under `assets/js`; a file in `assets/js/<folder>/` must belong to that module
  - `node test/smoke.js`
- **Running tests locally:**
  - Needs `jsdom` and `@electric-sql/pglite`: `npm install --no-save --no-package-lock`.
  - Then delete `node_modules/playwright*` so the preinstalled Playwright and browser are used.
- **Every PR:**
  - a section «اللي اتشال» (rule 11);
  - a table of button + role + RPC (rule 9);
  - ✕ or → back on every screen (rule 10);
  - search when a list has 9+ options (rule 12);
  - English digits 0-9 (rule 8).
- **Colours and fonts:**
  - Positive colour is `var(--c-positive)` (#00B0BD). Never write #2F7D5C.
  - Fonts are "Hiragino Kaku" and "BigVesta Arabic" only. No Google Fonts.
- **Hashes:** always check a hash with `git ls-remote origin <branch>` before sending it. Wrong hashes were sent earlier.
- **Commit trailer:**
  - `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  - `Claude-Session: https://claude.ai/code/session_01UqVZHZH3jijx3jfpsKSikH`
- **GitHub:** use `gh api` REST only. GraphQL and `gh pr` are refused.

## 1. Owner rules about the look (verbatim, dated)
The full list is `docs/owner-decisions/01-look-and-use/*` (generated into `docs/OWNER-DECISIONS.md`). The rules this chat made or applies most:

| Date | Owner's words | What it means |
|---|---|---|
| 2026-11-17 | (rule 6/UI refs) | Read `docs/ui-references/README.md` before any look change. «تصور الأول ومفيش تنفيذ قبل موافقته». |
| 2026-11-26 | «دايما في اي شاشة زرار لقفل الشاشة او زرار للرجوع للخلف، اكس او سهم» | Rule 10. |
| 2026-11-26 | «اي زرار بيفتح عدد كبير من البيانات دايما يبقي فيه اوبشن كتابة» | Rule 12. |
| 2026-11-26 | «كل اللي نعمله لازم يبقى موجود وما يتشالش غير بأمر مني» | Rule 11. |
| 2026-11-30 | «الرجوع يمين» | The back arrow is → at the **far right**. |
| 2026-11-30 | «وحد الدرجة دي» + «الاختيار 1» | Positive = #00B0BD `var(--c-positive)`. |
| 2026-12-06 | «موافق» + «ابدأ تطبيقه علي شاشات السوشيال الأربعة» | Swnw Calm style (`assets/css/swnw-calm.css` under `.calm`). |
| 2026-12-06 | «انت مش ملتزم بالاستايل الهادي يا زعيم» / «القايمة طويلة فشخ … محتاج تشوف طريقة للتعامل مع البيانات الضخمة مش ترصهم» | **Calm pattern for big data** — see below. Never long stacked lists. |
| 2026-12-06 | «موافق، الأسهم تفضل والأبرز اديني الخيارين كفلتر بالوصول وأعلى نسبة تفاعل» | «أداء البوستات» v2: arrows stay, the highlights filter by reach or engagement rate. |
| 2026-12-06 | «تمام للكل — طبق بالترتيب» | Meta Ads v2 and media buyer v2. |
| 2026-12-06 | «موافق على الاتنين، كمّل» | Creative and ROI tabs calm. Video attachments. |
| 2026-12-06 | «موافق، وصلّح الفلوس في تاب العائد كمان» | Money max 2 decimals + « ج.م», hidden by permission (#1217). |
| 2026-12-07 | «انا مش عايزك تلغي التايملاين اللي معمول دلوقتي» / «موافق، كمّل — بس ترتيب التايم لاين دا ما تلغيهوش» | Patient journey: restyle only; the timeline order stays. |
| 2026-12-08 | «ب بس حط لاين خفيف تحت سطر السكشن» | Mobile header option B (2 rows + light line). |
| 2026-12-08 | «شيل الجملة بتاعت قريته دي خالص، لما يخلص يظهر فقط تم الاطلاع علي الدليل» | System guides: reading is recorded automatically. |
| 2026-12-08 | «هو ايه يا عم الخرا ده؟ كل ما افتح شاشة الاقيها بقت كده» / «انا بتكلم على الشكل» | Mobile: no sideways page, toasts never above a popup, one «شرح النموذج», bottom sheets (#1300, #1303). |
| 2026-12-08 | (MoU) «الفونت دا مش بتاع سونو» / «العناوين سونو لكن النص نفسه مش سونو» | Documents use BigVesta and Hiragino only, for body text too. |
| 2026-12-08 | (MoU) «بلاش التوقيعات في جدول … مساحة مناسبة للتوقيع» + «يبقي في الصفحة اللي قبلها حتي لو هتصغر الكلام شوية» | Signatures without a table. Never leave a signature page on its own. |
| 2026-12-07 | (job ad) «فين الصوت والمزيكا والكفر والاوترو بتوعنا … وليه مفيش تيمة كرسي فاضي» | Every ad or reel uses the brand music, cover and outro, plus a theme that fits the topic. |

**Calm pattern for big data (approved 2026-12-06):**
- top-3 / bottom-3 highlight cards;
- «عرض الكل» with search, sort and 10 per page (mobile «عرض 10 كمان»);
- a detail sheet with every column;
- one «فلترة» chip that opens a sheet, with active filter chips that have ✕;
- separate cards on a grey canvas;
- 4 KPIs, plus «كل الأرقام» for the rest.

## 2. Done (merged on main)
| PR | Merge sha | What |
|---|---|---|
| #1189 | 778adfd5d | «أداء البوستات» calm v2 |
| #1190 | e30834130 | «التعليقات» calm v2 |
| #1191 | 80382257f | «إعلانات Meta» calm v2 (money ≤2 decimals + « ج.م», 4 KPIs + «كل الأرقام») |
| #1192 | 259c863a7 | «وكيل الإعلانات» calm v2 |
| #1197 | 366b1f0ed | Booking wizard + incomplete bookings. Migration `20261206230000_reception_booking_drafts.sql` |
| #1214 | 060123e8f | Design attachments: images or video (XHR upload, `-video-` in the storage path) |
| #1215 | c4d64bc19 | Meta creative + ROI tabs calm |
| #1217 | 47a09b383 | ROI money hidden by permission |
| #1220 | 3c4b2222f | Patient journey calm (scoped to `.rx-modal.jtl-modal`; the board is unchanged) |
| #1258 | a16f87b2b | meta-publish: retry the upload when the network drops |
| #1278 | 63f24ccea | «دليل النظام». Migration `20261208300000_system_guides.sql`, `scripts/publish-guide.mjs` |
| #1281 | d67555169 | Guides swipe reader |
| #1284 | 0cad2c48d | Guides auto-read (owner order to remove «قريته ✓») |
| #1286 | cb77323f1 | Mobile header B (`mobile-header-b.css`, health dot on 👤 + «تشخيص النظام» first in the menu) |
| #1300 | 270ae5d2d | Phones: the page never grows sideways (`overflow-x:clip` ≤860) — merged after the handover |
| #1304 | f3bb683ae | Reel QA gate (`scripts/reel-qa/reel_qa.py` + `probe.js`). Merged 2026-12-09 by main chat 8 on the owner's «نزّل فحص الريلز قبل الرفع». The test installs numpy/Pillow when CI lacks them. The prompt paragraph for the 2 scheduled tasks was sent to main chat 8 (it edits them) |
| #1297 | 3b54efe40 | Instinct voice 60-minute timeout + async wait (`vo_wait`, exit 75). The `vo.py` diff for the worker is in the PR |

Other deliverables, not merged on the dashboard:
- **Job ad:** branch `claude/job-ad-assets` @ `1b0ce85f0`, folder `job-ad-assets/`. Contains posts at 1350 and 1080, the cover, a 20 s silent reel and `caption.txt`. The brand music and outro could not be fetched here (proxy 403) and went to route 2.
- **Zamzam MoU:** v6 PDF, 14 pages, BigVesta and Hiragino. The owner said «خلاص تمام كده مظبوط». The signatures were moved onto the page before in v6 and sent to the owner. No reply was recorded after that.
  - **The source is LOST.** The old chat's container restarted and took `mou.html`, the v6 PDF and the fonts with it. No `.docx` was ever made (old chat confirmed 2026-12-08).
  - If an edit is asked: ask the owner to upload the v6 PDF again; it was sent to him in the old chat.
  - Then rebuild the HTML: A4, 14 pages; BigVesta for titles and body; Hiragino for digits and Latin text (no Tajawal); the official letterhead (skill `swnw-official-cover-letter`); signatures without a table, with room to sign, kept on the page before even if the text shrinks.
  - Push the source to the branch `claude/zamzam-mou-source` this time, so it is not lost again (main chat 8, 2026-12-08).
- **Mockup branches (reference only, never merge):**
  - `claude/calm-social-base` @ c5f45b28
  - `claude/mobile-header-mockup` @ 2ad75b73
  - `claude/system-guides-mockup` @ 8a1f49bb
  - `claude/journey-timeline-calm`
  - `claude/booking-wizard-mockup`
  - `claude/video-attachments`
  - `claude/calm-*-v2-mockup`

## 3. Waiting for the owner's approval (the exact words he needs to say in the main chat)
| PR | Head | What | The owner says |
|---|---|---|---|
| #1303 | 70fc1cdbc | Toasts wait behind popups; one «شرح النموذج» in the popup header; popups are bottom sheets on ≤860; ✕ added to «اعتماد/رفض» | «نزّل تصليح طبقات الموبايل (#1303)» |

## 3b. Opened by the successor chat (2026-12-09)
| PR / branch | Head | What | State |
|---|---|---|---|
| #1313 `claude/ads-daily-report` | 2d99281da | «التقرير اليومي للإعلانات»: one card + sheet in «إعلانات ميتا» and «وكيل الإعلانات». Read-only RPC `ads_daily_report` (migration 20261209120000, rollback, live dry-run `tests/ads-daily-report-live-rollback.sql`). Bookings use the live `lead_counts_booked`. The owner approved the mockup «موافق، ابدأ» | Waiting: main chat 8 live dry-run as the real roles, then the owner's OK to merge/apply. Separate item: make the meta-ads-sync cron hourly (main chat 8 + owner) |
| `claude/ads-daily-report-mockup` | 7d2f2a5ee | Mockup of the above | Reference only, never merge |
| `claude/content-inbox-dina` | aa5052ba / 7ba03d85 | Dr Dina owner video: v4 final (text follows the clip speech; line 3 «علاج آلام العمود الفقري» per owner; boxes at the bottom so the subject shows in full), cover v3, caption v3, upload payloads | Delivered. Main chat 8 uploads it as a draft |
| #1252 | 7bc9465fd | Superseded by #1312 (reception chat). It contains #1252 and renames the key to `agent_owns`. Skip migration 20261207870000 | Close #1252 after #1312 |

Lessons from 2026-12-09:
- Dr Dina reels use the kit as-is (owner «في اوترو وكفر وتواصل جاهزين…»): outro.mp4, contact_video.jpg and cover_template.png. Tajawal only.
- Don't let text boxes cover the subject: keep them at the bottom, above the 300 px player zone, with entrances that don't slide through that zone.
- In probe.js an <img> whose data: src happens to contain «logo» counts as a logo. Use CSS backgrounds for full-frame layers.
- There is no speech-to-text here or on the server. Ask the owner for the words.
- The swnw-reel-scenes skill line «Sono … body Tajawal» still needs fixing by someone with skill access.

## 4. Not finished / open offers
- **Reel quality complaint** (reel «وجع الأذن عند طفلك؟», 2026-12-08). Evidence is on `claude/reel-evidence-1208` (`docs/evidence/reel-2026-12-08/`; evidence only, never merge). Confirmed causes are in the #1304 body: (1) frame 0 is empty because the title fades in, and Facebook gets no cover (`meta-publish-process/index.ts:420`); (2) the caption is Tajawal because the skill `swnw-reel-scenes` SKILL.md §2 says «body Tajawal» — the owner or main chat must fix that skill line; (3) the repeat is NOT confirmed (43.37 s video ≈ 43.38 s voice) — needs the full MP4; (4) the caption box (y≈1352–1490) overlaps the content area (to 1450). **Scheduled tasks are edited by main chat 8 only, after the owner approves.**
- Known bug, not fixed: clicking «شرح النموذج» before the help data loads (about 4 s after sign-in) opens the general guide instead of the field guide (`dashboard-help.js`).
- Pre-existing failing tests on main in this environment: `reception-management-pilot-ui`, `sono-dashboard-ui`, `task-report-date-ui`.
- `#1296` (finance tables as cards on mobile) is not this chat's, but it completes #1300 for the finance screens.
- Offers made to the owner and not yet answered:
  - a Word version of the MoU;
  - fixing the titles of clauses 4 and 17 in the MoU;
  - «أول ميعاد فاضي» per doctor in the booking wizard;
  - the staff name in the journey window;
  - a retry button inside «مادة جديدة».
