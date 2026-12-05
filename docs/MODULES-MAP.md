# خريطة الموديولات — المرحلة 4، الخطوة صفر (المالك وافق 2026-12-04)

> **اللي اتنقل لحد دلوقتي:**
> - المخزن (`inventory/`): 13 ملف، #1102. المالك 2026-12-04 قال: «المركز قافل، اعمله دلوقتي».
> - الدفعة 1: الليدز (`leads/`) والإدارة (`management/`) وشاشة اليوم (`today/`) والعقود والأسعار (`contracts/`). المالك 2026-12-04 قال: «عايزين نكمل نقل باقي الموديولات الفولدرات علشان التعديلات تبقى اسرع».
> - الدفعة 2: الموارد البشرية (`hr/`)، 40 ملف، #1104.
> - الدفعة 3: المرضى والدكاترة والتمريض (`patients/`)، 20 ملف، #1107. `nutrition-view.js` و`publication-text.js` فضلوا مشتركين (`KEEP_SHARED`).
> - الدفعة 4: المحتوى والتصميم والنشر (`content/`)، 57 ملف، #1108. فيه 6 ملفات بتحمّل الخطوط والقوالب بالنسبة لمكانها، فاتعدّلت لـ`'../../'`، و`tests/reel-cover-assets-ui.cjs` بيحرس ده.
> - الدفعة 5: الحسابات (`finance/`)، 52 ملف، #1110.
> - الدفعة 6: الاستقبال (`reception/`)، 63 ملف، ومعاهم `arrival-collect.js` اللي جه في #1105.

## قاعدة ثابتة من النهارده (2026-12-04)
- **أي ملف جديد يتعمل في فولدر الموديول بتاعه** (`assets/js/<module>/`)، لو الموديول ده ليه فولدر. دلوقتي ده يخص `inventory/`، وكل موديول هيتنقل بعد كده هيمشي على نفس القاعدة.
- **أي موديول جديد خالص (وأولهم ملفات زمزم)** ياخد فولدر لوحده من أول ملف: نضيف قاعدة باسمه في `MODULES` جوه `scripts/modules-map.mjs`، وكل ملفاته تتعمل في `assets/js/<module>/`.
- في `index.html` والاختبارات المسار بيتكتب كامل (`assets/js/inventory/x.js`). والملف الجديد في `tests/index-assets.txt` بيتحط في مكانه الأبجدي.
- `tests/modules-map.cjs` بيقع في حالتين: لو ملف اتعمل برّه فولدر موديول ليه فولدر، أو لو ملف جوه فولدر واسمه بيقول إنه تبع موديول تاني.
> الاقتراح الكامل: ترتيب التنفيذ وضمانات الأمان والمخاطر وطريقة الرجوع، في قسم «الخطة» تحت.

## إزاي الملف بيتعرف تبع أنهي موديول
- `scripts/modules-map.mjs` بيحدد موديول كل ملف في `assets/js/` من **اسمه** (قواعد بالترتيب، وأول قاعدة تنطبق هي اللي بتكسب).
- أي ملف مفيش قاعدة بتنطبق عليه بيتحسب «مشترك»، وبيفضل مكانه.
- **الملف الجديد مش محتاج يتسجل في أي حتة**: اسمه هو اللي بيحدد موديوله، فمفيش قايمة تتعدّل في كل PR ومفيش تعارضات.
- لعرض الخريطة الحالية: `node scripts/modules-map.mjs`، أو `--summary` للأعداد بس.
- `tests/modules-map.cjs` (`// ci:fast`) بيتأكد إن الأمثلة الثابتة متصنّفة صح، وإن كل ملف ليه موديول واحد بس.

## الخطة (لما المالك يأمر بالنقل)
1. **الترتيب:** المخزن الأول (أصغرهم)، بعده الليدز، العقود والأسعار، شاشة اليوم، الإدارة والتقارير، المرضى، الموارد البشرية، المحتوى، الحسابات، وفي الآخر الاستقبال. لازم أسبوع من غير مشاكل قبل ما ننتقل للموديول اللي بعده.
2. **كل PR:** نقل ملفات (`git mv`) وتعديل المسارات بس، من غير أي تغيير في الكود. ونفس عدد الملفات ونفس محتواها حرف بحرف (قاعدة 11: مفيش حاجة تتشال).
3. **الضمانات:**
   - `tests/index-assets-guard.cjs`، ومعاه فحص الصفحات التانية (`my-turn.html`، `partner.html`، `patient-portal/`…).
   - الاختبارات الكاملة لازم تنجح، مش المسار السريع بس.
   - فحص على اللايف لشاشات الموديول بعد النشر.
4. **السيرفر وقت النشر:** الـrelease بيقف على REVIEW وبيقول «files removed» (الملفات المنقولة، وconfig.js لو اتغيّر). **ده متوقع**، ولازم يتكتب في جسم كل PR نقل. الشات الرئيسي بيعتمده بعد ما يتأكد إن الملفات اتنقلت مش اتمسحت.
5. **ملفات بتحمّل ملفات تانية بالمسار:** زي `ui-titles.js` و`today-operations-consistency.js` و`config.js` (`loadOnce`). المسار جواها بيتعدّل، فالـsha256 بتاعها بيتغيّر. التحقق إن الملف بيرجع متطابق حرف بحرف لما نشيل اسم الفولدر الجديد من المسار. وأي سطر في `config.js` اتعدّل بيتكتب بالظبط في جسم الـPR.
6. **ملفات بتحمّل حاجات بالنسبة لمكانها** (`document.currentScript.src`): أي نقل لفولدر أعمق لازم يزوّد `../`. `grep currentScript` قبل أي نقل.
7. **الرجوع:** revert للـPR (commit واحد) وبعدها update-now، أو `rollback-release-parallel.sh` على السيرفر.

## اختبارات الموديول بس (2026-12-04، `scripts/test-scope.mjs`)
- **PR بيلمس موديول واحد** بيشغّل اختبارات الموديول ده بس، ومعاها الحراس المشتركين (smoke وdigits وindex-assets وversion-tokens وhelp وmodules-map وstamp-versions وcache-assets)، متقسمين على نفس الـ6 shards. والـsyntax واختبارات `ci:fast` بيفضلوا شغالين في `feature-syntax` زي ما هم. الموديول هنا معناه ملفات `assets/js/<module>/`.
- **اختبارات الموديول = أي اختبار بيذكر ملف من فولدره**، سواء `x.js` أو `x.css` بنفس الاسم أو اسم في قايمة تحميل زي `'reception/x'`. ومعاها الاختبارات اللي الـPR ضافها أو عدّلها.
- **مش بتتحسب لمسة موديول:** ملف CSS بنفس اسم ملف في الموديول، وسطور `index.html` اللي بتشاور على ملفاته بس، وملفات الدليل (`dashboard-help-data/fields` و`build-dashboard-help.py`)، والاختبارات، و`docs/`.
- **أي حاجة تانية ترجّع الاختبارات الكاملة:** ملف مشترك في `assets/js/`، أو `config.js`، أو migration (`supabase/`)، أو workflow، أو `scripts/`، أو `server/`، أو صفحة HTML تانية، أو صورة، أو helper اختبارات، أو موديولين في نفس الـPR.
- **`main` نفسه بيشغّل الاختبارات الكاملة بعد كل دمج.** لو وقع، بيتفتح issue `main-red` وPR رجوع جاهز (`docs/FAST-LANE.md`).
- القرار وأسبابه بيتكتبوا في الـjob summary بتاع `scope` في الـTests workflow.

## الخريطة وقت كتابة الملف (2026-12-04، بعد الدفعة 6)

```
inventory    13  المخزن
leads         9  الليدز
contracts    20  العقود والأسعار
today        15  شاشة اليوم
finance      52  الحسابات
reception    63  الاستقبال
hr           41  الموارد البشرية
patients     20  المرضى والدكاترة والتمريض
content      57  إنتاج المحتوى والتصميم والنشر
management   10  الإدارة والتقارير
shared       53  مشترك (يفضل مكانه)
total       353
```

### المخزن — `inventory` (13)

`inventory/inventory-batch-dates.js` · `inventory/inventory-catalog-import.js` · `inventory/inventory-direct-invoice.js` · `inventory/inventory-fixed-price.js` · `inventory/inventory-look.js` · `inventory/inventory-patient-supplies.js` · `inventory/inventory-supplies.js` · `inventory/inventory-tracking.js` · `inventory/inventory-workspace.js` · `inventory/medicines-pricing.js` · `inventory/performer-supplies.js` · `inventory/pharmacy-buy.js` · `inventory/render-inventory.js`

### الليدز — `leads` (9)

`leads/leads-archive-permission-column.js` · `leads/leads-booking-funnel.js` · `leads/leads-dashboard-look.js` · `leads/leads-edit-details.js` · `leads/leads-latest-booking.js` · `leads/leads-missing-data-enhancement.js` · `leads/leads-revenue.js` · `leads/portal-booking-requests.js` · `leads/render-leads.js`

### العقود والأسعار — `contracts` (20)

`contracts/center-master-review.js` · `contracts/contract-marketing.js` · `contracts/contract-navigation.js` · `contracts/contract-price-rules.js` · `contracts/contract-price-workspace.js` · `contracts/contract-service-mapping.js` · `contracts/contracting-document-send.js` · `contracts/contracting-partnership-letterhead.js` · `contracts/contracting-partnership-pdf.js` · `contracts/contracting-partnership-runtime-fix.js` · `contracts/contracting-partnerships.js` · `contracts/doctor-contracts-ui.js` · `contracts/doctor-contracts-v2.js` · `contracts/legal-docs.js` · `contracts/partner-portal.js` · `contracts/price-import-reader.js` · `contracts/price-list-governance.js` · `contracts/price-name-review.js` · `contracts/render-contracting-entities.js` · `contracts/render-org-legal.js`

### شاشة اليوم — `today` (15)

`today/daily-clinics.js` · `today/ops-panels.js` · `today/today-auto-bookings.js` · `today/today-operations-calls.js` · `today/today-operations-consistency.js` · `today/today-operations-display.js` · `today/today-operations-finalize.js` · `today/today-operations-queue.js` · `today/today-operations-sandbox.js` · `today/today-operations-service-request-v3.js` · `today/today-operations-unified.js` · `today/today-operations-v2.js` · `today/today-operations.js` · `today/today-review-inbox.js` · `today/today-shortcuts.js`

### الحسابات — `finance` (52)

`finance/account-breakdown.js` · `finance/accountant-workspace.js` · `finance/accounting-overview.js` · `finance/accounting-shell.js` · `finance/accounts-cards.js` · `finance/booking-cash-view.js` · `finance/business-day.js` · `finance/collect-visit.js` · `finance/count-check.js` · `finance/days-cards.js` · `finance/drawer-requests.js` · `finance/entity-claims-print.js` · `finance/entity-claims.js` · `finance/finance-account-statements.js` · `finance/finance-advances.js` · `finance/finance-bank.js` · `finance/finance-business.js` · `finance/finance-cash.js` · `finance/finance-channels.js` · `finance/finance-contract-signature.js` · `finance/finance-controls.js` · `finance/finance-day-movements.js` · `finance/finance-doctor-accounts.js` · `finance/finance-doctor-dues.js` · `finance/finance-doctor-payout.js` · `finance/finance-doctors.js` · `finance/finance-expenses-claims.js` · `finance/finance-labels.js` · `finance/finance-masa-net.js` · `finance/finance-masa-payments.js` · `finance/finance-permissions.js` · `finance/finance-reports.js` · `finance/finance-shift-movements.js` · `finance/finance-staff-insurance.js` · `finance/finance-staff-settlement.js` · `finance/finance-staff-tax.js` · `finance/finance-statement-import.js` · `finance/finance-suppliers.js` · `finance/finance-today.js` · `finance/finance-treasury.js` · `finance/fix-visit-money.js` · `finance/insurance-billing.js` · `finance/insurance-contracts.js` · `finance/ledger-editor.js` · `finance/main-treasury-count.js` · `finance/month-end-accounts.js` · `finance/multi-payment-note.js` · `finance/partner-accounts.js` · `finance/payment-proof.js` · `finance/render-accounting.js` · `finance/tax-status.js` · `finance/treasury-accordion.js`

### الاستقبال — `reception` (63)

`reception/arrival-collect.js` · `reception/auto-booking-requests.js` · `reception/booking-actions.js` · `reception/duplicate-service.js` · `reception/fix-visit.js` · `reception/masa-archive.js` · `reception/masa-booking-source.js` · `reception/multi-service-pick.js` · `reception/my-turn.js` · `reception/patient-invoice-print.js` · `reception/peer-handover.js` · `reception/queue-display.js` · `reception/queue-room.js` · `reception/reception-activity-log.js` · `reception/reception-arrived-collect.js` · `reception/reception-auto-book.js` · `reception/reception-booking-discount.js` · `reception/reception-booking-plus.js` · `reception/reception-bridge.js` · `reception/reception-collect-once.js` · `reception/reception-collect-review.js` · `reception/reception-controls.js` · `reception/reception-day-capacity.js` · `reception/reception-doctor-payout.js` · `reception/reception-drawer.js` · `reception/reception-execute-all.js` · `reception/reception-fallback.js` · `reception/reception-family-legacy.js` · `reception/reception-follow-up.js` · `reception/reception-follow-ups.js` · `reception/reception-home-tiles.js` · `reception/reception-legacy-package.js` · `reception/reception-look.js` · `reception/reception-manual-time.js` · `reception/reception-minicards.js` · `reception/reception-no-meter.js` · `reception/reception-overbook.js` · `reception/reception-owed.js` · `reception/reception-patient-documents.js` · `reception/reception-patient-extras.js` · `reception/reception-patient-search.js` · `reception/reception-payer-kind.js` · `reception/reception-referrer.js` · `reception/reception-reminders.js` · `reception/reception-same-patient.js` · `reception/reception-service-later.js` · `reception/reception-service-orders.js` · `reception/reception-services.js` · `reception/reception-shared.js` · `reception/reception-shift-expenses.js` · `reception/reception-shift-guard.js` · `reception/reception-shift-reminder.js` · `reception/reception-shifts-view.js` · `reception/reception-vezeeta-paste.js` · `reception/reception-visit-supplies.js` · `reception/reception-visit-usage.js` · `reception/reception-workspace.js` · `reception/render-bookings.js` · `reception/service-invoice-print.js` · `reception/service-mapping-review.js` · `reception/service-orders-rules.js` · `reception/service-search-picker.js` · `reception/service-select-search.js`

### الموارد البشرية — `hr` (41)

`hr/employee-assistant.js` · `hr/employee-debt.js` · `hr/employee-performance.js` · `hr/employee-profile.js` · `hr/hr-account-linking-fix.js` · `hr/hr-actions.js` · `hr/hr-attendance-core.js` · `hr/hr-attendance-hub.js` · `hr/hr-attendance-reports.js` · `hr/hr-closures.js` · `hr/hr-custody.js` · `hr/hr-early-leave.js` · `hr/hr-insurance.js` · `hr/hr-job-catalog.js` · `hr/hr-mission.js` · `hr/hr-navigation.js` · `hr/hr-offboarding.js` · `hr/hr-overtime.js` · `hr/hr-payroll-workspace.js` · `hr/hr-people-list.js` · `hr/hr-presence.js` · `hr/hr-shift-swaps.js` · `hr/hr-shifts.js` · `hr/hr-tax.js` · `hr/hr-today-inbox.js` · `hr/hr-work-schedule.js` · `hr/job-duties-data.js` · `hr/job-duties.js` · `hr/learning-brief.js` · `hr/my-contract.js` · `hr/render-mykpi.js` · `hr/render-performance.js` · `hr/render-staffkpi.js` · `hr/schedule-history.js` · `hr/staff-assistant.js` · `hr/staff-profile.js` · `hr/training-course-data.js` · `hr/training-evaluation.js` · `hr/training-videos.js` · `hr/weekly-plan.js` · `hr/workforce-prices.js`

### المرضى والدكاترة والتمريض — `patients` (20)

`patients/child-assessment-forms.js` · `patients/clinical-drafts.js` · `patients/doctor-grades.js` · `patients/doctor-schedule.js` · `patients/lab-link-review.js` · `patients/nurse-performer.js` · `patients/nursing-day-ops.js` · `patients/nursing-home.js` · `patients/nursing-triage-strip.js` · `patients/patient-actions-nursing.js` · `patients/patient-actions.js` · `patients/patient-file-look.js` · `patients/patient-files-prewarm.js` · `patients/patient-profile-ui.js` · `patients/patient360.js` · `patients/portal-visibility-controls.js` · `patients/psychology-workspace.js` · `patients/render-clinic-info.js` · `patients/render-patient-verification.js` · `patients/render-patients.js`

### إنتاج المحتوى والتصميم والنشر — `content` (57)

`content/ai-clips.js` · `content/before-after-content.js` · `content/carousel-content.js` · `content/comment-lessons.js` · `content/comments-post-filters.js` · `content/comments.js` · `content/content-ai.js` · `content/content-proofreading.js` · `content/content-rating.js` · `content/content-sources.js` · `content/content-text.js` · `content/design-before-after.js` · `content/design-budget.js` · `content/design-composer.js` · `content/design-copy.js` · `content/design-cover-template.js` · `content/design-dina-template.js` · `content/design-doctor-template.js` · `content/design-editor-layout.js` · `content/design-expansion.js` · `content/design-files.js` · `content/design-inputs.js` · `content/design-panel-color.js` · `content/design-source.js` · `content/design-studio.js` · `content/digital-team-chat.js` · `content/digital-team-communications.js` · `content/digital-team-server-chat.js` · `content/digital-team.js` · `content/dina-content.js` · `content/doctor-content.js` · `content/doctor-template-map.js` · `content/file-name-check-badges.js` · `content/media-thumbs.js` · `content/publication-preview.js` · `content/reel-cover.js` · `content/render-adsroi.js` · `content/render-archive.js` · `content/render-comments.js` · `content/render-design.js` · `content/render-mediabuyer.js` · `content/render-metaads.js` · `content/render-production.js` · `content/render-publish.js` · `content/render-review.js` · `content/render-tasks.js` · `content/sono-ai-assist.js` · `content/studio-storyboard.js` · `content/task-file-scan-summary.js` · `content/task-stage-navigation.js` · `content/task-work.js` · `content/tiktok-drafts.js` · `content/tiktok-post-panel.js` · `content/video-storyboard.js` · `content/video-studio.js` · `content/website-publish.js` · `content/website-requests.js`

### الإدارة والتقارير — `management` (10)

`management/admin-workspace.js` · `management/administrative-assistant-center.js` · `management/administrative-assistant.js` · `management/business-intelligence-automation.js` · `management/business-intelligence-strategy.js` · `management/business-intelligence.js` · `management/indicator-reports.js` · `management/management-navigation.js` · `management/render-reports.js` · `management/staff-targets.js`

### مشترك (يفضل مكانه) — `shared` (53)

`app.js` · `approvals-banner.js` · `auth.js` · `back-nav.js` · `branch-selector.js` · `claude-controls.js` · `dashboard-help-data.js` · `dashboard-help-fields.js` · `dashboard-help.js` · `db.js` · `drive.js` · `file-drop-paste.js` · `floating-dock.js` · `home-charts.js` · `home-welcome-redesign.js` · `i18n-dictionary.js` · `i18n.js` · `icd11-picker.js` · `instinct-assistant.js` · `latin-digits.js` · `nav-state.js` · `navigation-ui.js` · `nutrition-view.js` · `observer-throttle.js` · `pages-redirect.js` · `personal-home.js` · `publication-text.js` · `quick-actions-fab.js` · `render-admin.js` · `render-summary.js` · `role-landing.js` · `roles.js` · `scroll-top.js` · `search-destinations.js` · `section-icons.js` · `select-search.js` · `sia-ui.js` · `source-fix.js` · `summary-v2.js` · `swnw-print.js` · `system-diagnostics-launcher.js` · `system-diagnostics-page.js` · `system-error-monitor.js` · `test-records.js` · `tips-coach.js` · `toast.js` · `turnstile-gate.js` · `ui-motion.js` · `ui-titles.js` · `update-notice.js` · `upload-box.js` · `usage-heatmap.js` · `workflow.js`
