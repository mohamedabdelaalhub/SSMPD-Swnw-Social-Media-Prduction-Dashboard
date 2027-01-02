/* Local navigation catalogue. No business data requests or permission changes. */
(function(root){'use strict';
var aliases={questions_decisions:'أسئلة قرارات اعتماد أسئلة الدعم الفني كلود سؤال رد رفض أرشيف الأسئلة مستنيني',doctor_account:'حسابي حساب الطبيب مستحقاتي نصيبي ما صرف لي المتبقي لي فلوسي حساب الدكتور',doctor_day:'عيادتي اليوم عيادتي النهارده حالاتي الدكتور الطبيب نادي المريض ابدأ الكشف',instinct:'مساعد انستنكت انستنكت instinct ذكاء اصطناعي ai اسأل سؤال ملاحظات',reports:'تقارير reports تقرير خزنة إيرادات مستحقات اقفال فلاش',training_evaluation:'تدريب تقييم دورة كورس اختبار امتحان تكليف مقابلة training evaluation exam course',system_guides:'دليل النظام دليل ادلة شرح طريقة الاستخدام pdf قريته guide guides manual',home:'الرئيسية الصفحة الشخصية بروفايل profile home',summary:'ملخص overview',production:'بوست منشور محتوى كتابة post content',review:'مراجعة اعتماد المحتوى approval',design:'تصميم صور فيديو ريلز كاروسيل design',publish:'نشر جدولة scheduled publishing',patients:'مرضى مريض ملف ملفات ارشيف patients archive',leads:'ليد عملاء تواصل leads crm',tasks:'تاسك تكليف مشروع مراحل tasks projects',admin:'ادارة مستخدم موظف موظفين صلاحيات users settings permissions',inventory:'مخزن مخازن جرد مستلزمات شراء توريد صرف inventory stock supplies',accounting:'حسابات مالية محاسبة accounting finance',reception_services:'حجز حجوزات موعد مواعيد ربط طبيب تواجد استقبال زيارة خدمات booking appointments reception الاستقبال والخدمات عيادات خارجية outpatient',hospital_support:'الخدمات المساندة أمن بوابة نظافة مغسلة مفارش مغسلة الموتى مستشفى security housekeeping laundry mortuary',lab_radiology:'معمل تحاليل عينات نتائج أشعة سونار دوبلر إيكو صيانة أجهزة كواشف lab radiology',inpatient_services:'إقامة داخلية اقامة داخلية مستشفى زمزم أسرة سراير دخول عمليات inpatient zamzam',booking_cash:'خزنة تحصيل استلام نقدية cash',contracting_entities:'جهات شركات عقود تعاقد insurance contracts',clinic_info:'شات بوت chatbot معلومات تحديث',org_legal:'الشركة الفروع سجل تجاري بطاقة ضريبية ختم تراخيص ترخيص بنك حساب بنكي IBAN company branch license',indicator_reports:'مؤشرات تقرير توصيات اجراءات reports indicators',staff_kpi:'اداء الموظفين الفريق kpi',performance:'اداء المنشورات البوستات posts analytics',my_kpi:'ادائي الشخصي',metaads:'اعلانات ميتا فيسبوك meta ads',mediabuyer:'وكيل الاعلانات media buyer'};
var features=[
 ['ledger-chart','الشجرة المحاسبية','شجرة حساب اضافة حساب تعديل حساب حذف حساب chart accounts tree','cash','chart'],
 ['ledger-manual','الأرصدة والتصحيحات','قيد مسودة افتتاحي تصحيح عكس تعديل حذف journal draft correction','cash','manual'],
 ['ledger-trial','القيود وميزان المراجعة','قيود ميزان مراجعة ledger trial balance','cash','ledger'],
 ['doctor-contracts','الأطباء والأتعاب','عقود الأطباء والموظفين اعتماد مراجعة عقد طبيب دكتور دكاترة نسب اتعاب موظف موظفين عقود الموظفين ممرض تمريض doctors contracts staff','cash','doctors'],
 ['doctor-accounts','حساب الأطباء','حساب الأطباء رصيد الدكتور مستحق كشف حساب دكتور دكاترة مستحقات الأطباء doctor accounts statement','cash','doctor-accounts'],
 ['staff-tax','سداد ضريبة المرتبات','سداد ضريبة المرتبات ضريبة كسب العمل ضريبة الدخل الموظفين المصلحة income tax payroll withholding','cash','staff-tax'],
 ['staff-settlement','مخالصات الموظفين','مخالصة نهائية إنهاء خدمة استقالة شهادة خبرة تسوية الموظف settlement end of service','cash','staff-settlement'],
 ['staff-insurance','سداد التأمينات','سداد التأمينات تأمينات اجتماعية تأمين طبي استقطاع حصة المركز تأمينات الموظفين insurance premium','cash','staff-insurance'],
 ['pricing-services','الخدمات والتسعير','تسعير خدمة اسعار سعر تكلفة services pricing prices','pricing','services'],
 ['pricing-packages','الباكجز','باقة باقات باكج باكدج packages bundles','pricing','packages'],
 ['pricing-supplies','المستلزمات والتسعير','مستلزم مستلزمات تكلفة supplies pricing','pricing','supplies'],
 ['cash-shifts','الخزائن والورديات','خزنة خزينة وردية نقدي cash register shifts','cash','shifts'],
 ['cash-invoices','الخدمات والفواتير','فاتورة فواتير مديونية invoices billing','cash','invoices'],
 ['cash-payments','التحصيل','تحصيل دفع مدفوعات payments collections','cash','payments'],
 ['cash-requests','طلبات الصرف والاسترداد','صرف استرداد رد مستحقات refund disbursement','cash','requests'],
 ['cash-owe','اللي علينا واللي لينا','ديون الموردين مطالبات التأمين مستحقات الجهات متأخرة اعمار الديون owe debts receivables claims','cash','owe'],
 ['cash-suppliers','الموردون والمرتجعات','مورد موردين توريد مرتجع suppliers returns','cash','suppliers'],
 ['cash-payroll','المرتبات والسلف','مرتب رواتب راتب سلفة سلف payroll salaries','cash','payroll'],
 ['cash-advances','مقدمات الحجز والتأكيد','مقدم عربون تأكيد حجز booking advances','cash','advances'],
 ['cash-insurance','التأمين','تأمين مطالبات insurance claims','cash','insurance'],
 ['cash-bank','البنك والبطاقات','بنك فيزا بطاقات تحويل bank cards','cash','bank'],
 ['cash-assets','الأصول والإهلاك','اصل اصول اهلاك assets depreciation','cash','assets'],
 ['cash-taxes','الضرائب','ضريبة ضرائب taxes','cash','taxes'],
 ['cash-cases','فروق الخزينة','فرق عجز زيادة خزينة جرد cash difference','cash','cases'],
 ['cash-shift-expenses','مصروفات الورديات','مصروف وردية نثريات مصروفات shift expenses','cash','shift-expenses','review'],
 ['cash-reports','القوائم المالية','قوائم مالية ارباح خسائر ميزانية دخل تدفقات statements profit loss balance sheet','cash','reports','review'],
 ['cash-masa-payments','تحصيل ماسا','ماسا تحصيل قديم masa','cash','masa-payments','review'],
 ['cash-masa-net','صافي القديم (ماسا)','ماسا صافي قديم masa net','cash','masa-net','review'],
 ['cash-audit','سجل المراجعة','سجل مراجعة تدقيق مين عمل audit log','cash','audit','review'],
 ['cash-settings','الخزن والإقفال','اعدادات خزن خزينة اقفال فترة settings close period','cash','settings','review']
];
/* The label and path come from the accounting menu itself (owner 2026-11-25: one name per screen); the old name stays a search word. */
function shellLabel(sec,fallback){var S=root.SSMPDAccountingShell;return S&&S.label&&S.label(sec)||fallback;}
function shellGroup(sec,fallback){var S=root.SSMPDAccountingShell,g=S&&(S.groups||[]).find(function(x){return x.items.some(function(i){return i[0]===sec;});});return g&&g.name||fallback;}
/* Reception «التحصيل والمستلزمات» sub-tabs and key action buttons (owner 2026-11-22): [id,label,terms,subTab,actionButton] */
var rxFeatures=[
 ['rx-summary','الحساب والفواتير','فواتير حساب المريض مديونية تحصيل invoices','summary',''],
 ['rx-collect','تسجيل تحصيل','تسجيل تحصيل تحصيل فاتورة دفع من المريض سداد collect payment','summary','collect'],
 ['rx-credit','استخدام رصيد المريض','رصيد المريض استخدام رصيد credit','summary','credit_apply'],
 ['rx-stock','المستلزمات والمخزون','مستلزمات مخزون جرد تحويل مخزن stock inventory','stock',''],
 ['rx-shifts','الخزن والورديات','خزنة خزن خزينة وردية ورديات فتح وردية اغلاق وردية shifts','shifts',''],
 ['rx-controls','التعاقدات والتصحيحات','تعاقدات تصحيحات ارصدة الاطباء جهة عقد جهة تصحيح','controls',''],
 ['rx-request','طلب مالي / استرداد','طلب مالي استرداد رد فلوس مصروف مصروفات تصحيح طريقة الدفع اشعار دائن refund','controls','request'],
 ['rx-void','إلغاء خدمة','الغاء خدمة خدمة اتدخلت بالغلط الغاء service void','controls','request'],
 ['rx-followup','المتابعة والتواصل','متابعة تواصل مهمة متابعة رسالة مسودة تواصل تثبيت مصدر الحجز followup','','','followup'],
 ['rx-reports','التقارير والتحليل','تقارير تحليل اعلان انفاق مصدر الحجز reports','reports','']
];
function rxOpen(r,navigate){navigate('reception_services');
 /* owner 2026-11-29: «استخدام رصيد المريض» landed on «تشغيل اليوم»: the live screen loads slower than the old fixed 150/250 ms waits.
    Now each step waits for its own button (section → sub-tab → action, up to 10 s each); if the section list is not on screen it goes
    back, and as a last resort opens the section directly (SSMPDReception.openSection). */
 var key=r.rx.section||'operations',host=function(){return document.getElementById('view-container')||document;};
 function waitFor(find,done,ms){var end=Date.now()+(ms||10000);(function tick(){var el=find();if(el){done(el);return;}if(Date.now()>end){done(null);return;}setTimeout(tick,100);})();}
 var backs=0,ticks=0,direct=false;
 waitFor(function(){ticks++;var sec=host().querySelector('[data-rx-section="'+key+'"]');if(sec)return sec;var back=host().querySelector('[data-rx-action="back"]');
   if(back&&backs<4){backs++;back.click();}
   else if(!direct&&ticks>15&&root.SSMPDReception&&root.SSMPDReception.openSection){direct=true;Promise.resolve(root.SSMPDReception.openSection(key)).catch(function(){});}
   return null;},function(sec){if(sec)sec.click();
  if(!r.rx.tab&&!r.rx.action)return;
  waitFor(function(){return r.rx.tab?host().querySelector('[data-rx-action="operations-tab"][data-id="'+r.rx.tab+'"]'):host();},function(t){if(t&&r.rx.tab)t.click();
   if(!r.rx.action)return;
   waitFor(function(){return host().querySelector('[data-rx-action="'+r.rx.action+'"]');},function(b){if(b)b.click();});});});}
function normal(v){return String(v||'').normalize('NFKD').replace(/[\u064b-\u065f\u0670\u0640]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').toLowerCase().replace(/\s+/g,' ').trim().replace(/(^| )ال/g,'$1');}
function t(v){return root.SSMPDI18n?root.SSMPDI18n.t(v):v;}
function catalog(admin,tabs){var R=root.SSMPDRoles,T=root.SSMPDUITitles,rows=[];Object.keys(T.tabs).forEach(function(tab){if(tabs.indexOf(tab)<0||!R.canSeeTab(admin,tab))return;var label=T.label(tab,admin);rows.push({id:'tab-'+tab,tab:tab,label:t(label),path:t('فتح القسم'),terms:label+' '+t(label)+' '+(aliases[tab]||'')});});if(tabs.indexOf('accounting')>=0&&R.canModuleAction(admin,'accounting','view'))features.forEach(function(f){if((f[0].startsWith('ledger-')||f[5]==='review')&&!(R.hasAnyRole(admin,['super_admin','general_manager'])||R.hasAnyRole(admin,['financial_manager'])&&R.canModuleAction(admin,'accounting','update')))return;rows.push({id:f[0],tab:'accounting',sub:f[3],section:f[4],label:t(shellLabel(f[4],f[1])),path:t('الحسابات')+' / '+t(shellGroup(f[4],f[3]==='pricing'?'التسعير':'الخزينة اليومية')),terms:shellLabel(f[4],f[1])+' '+f[1]+' '+t(f[1])+' '+f[2]});});var investment=root.document.querySelector('#user-dropdown a.ud-item[href*="sono-dashboard"]');if(investment&&(R.isSuperAdmin(admin)||admin.role==='general_manager'))rows.push({id:'investment',label:t('لوحة مؤشرات الاستثمار'),path:t('يفتح في تبويب آخر'),terms:'لوحة مؤشرات الاستثمار تحليل الإيراد الايرادات حاسبة فرع جديد investment revenue dashboard',external:investment});if(tabs.indexOf('reception_services')>=0&&R.canSeeTab(admin,'reception_services'))rxFeatures.forEach(function(f){rows.push({id:f[0],tab:'reception_services',rx:{tab:f[3],action:f[4],section:f[5]},label:t(f[1]),path:t('التحصيل والمستلزمات'),terms:f[1]+' '+t(f[1])+' '+f[2]});});return rows;}
function find(term,admin,tabs){var q=normal(term),words=q.split(' ');if(q.length<2)return [];return catalog(admin,tabs).map(function(r){var hay=normal(r.terms);if(!words.every(function(w){return hay.includes(w);}))return null;var label=normal(r.label);r.rank=label===q?0:label.startsWith(q)?1:label.includes(q)?2:3;return r;}).filter(Boolean).sort(function(a,b){return a.rank-b.rank;}).slice(0,12);}
function open(id,admin,tabs,navigate){var r=catalog(admin,tabs).find(function(r){return r.id===id;});if(!r)return false;if(r.external){r.external.click();return true;}if(r.rx){rxOpen(r,navigate);return true;}if(r.sub){if(!root.SSMPDRenderAccounting)return false;root.SSMPDRenderAccounting.selectSection(r.sub,r.section);if(r.sub==='cash'&&root.SSMPDFinanceCash&&root.SSMPDFinanceCash.openSection)root.SSMPDFinanceCash.openSection(r.section);}navigate(r.tab);return true;}
root.SSMPDSearchDestinations={find:find,open:open,catalog:catalog};
})(window);
