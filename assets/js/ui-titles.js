/* Display labels only. Role keys, assignments and authorization stay in roles.js. */
(function(root){'use strict';
var tabs={doctor_day:'عيادتي اليوم',doctor_account:'حسابي',reports:'التقارير',human_resources:'الموارد البشرية',training_evaluation:'التدريب والتقييم',system_guides:'دليل النظام',price_lists:'الخدمات ولوائح الأسعار',home:'الرئيسية الشخصية',questions_decisions:'الأسئلة والقرارات',summary:'الملخص العام',production:'إنتاج المحتوى',review:'إدارة المحتوى',design:'شاشة التصميم',publish:'النشر',comments:'التعليقات',clinic_info:'تحديث بيانات الشات بوت',org_legal:'بيانات الشركة والفروع',performance:'أداء البوستات',indicator_reports:'تقارير المؤشرات والإجراءات',staff_kpi:'أداء الفريق',my_kpi:'أدائي',archive:'الأرشيف',patients:'أرشيف المرضى',leads:'إدارة الليدز والتواصل',contracting_entities:'جهات التعاقد',admin:'لوحة التحكم',metaads:'إعلانات Meta Ads',mediabuyer:'وكيل الإعلانات',reception_services:'خدمات العيادات الخارجية',inpatient_services:'خدمات الإقامة الداخلية',hospital_support:'الخدمات المساندة',lab_radiology:'المعمل والأشعة',booking_cash:'خزينة الاستقبال والحجوزات',accounting:'الحسابات',tasks:'المهام',inventory:'المخزن والجرد',instinct:'مساعد إنستنكت'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function localized(value,cls){return '<span'+(cls?' class="'+cls+'"':'')+' data-i18n-text="'+encodeURIComponent(value)+'">'+esc(root.SSMPDI18n.t(value))+'</span>';}
function roles(admin){var all=[admin.role].concat(root.SSMPDRoles.rolesOf(admin)||[]),seen={};return all.filter(function(k){if(!k||seen[k])return false;seen[k]=true;return true;});}
function chips(admin){return '<div class="account-roles" role="list" aria-label="أدوار الحساب" data-i18n-aria-label="'+encodeURIComponent('أدوار الحساب')+'">'+roles(admin).map(function(k,i){return '<span class="role-badge account-role-chip'+(!i?' is-primary':'')+'" role="listitem">'+localized(root.SSMPDRoles.label(k))+'</span>';}).join('')+'</div>';}
function identity(admin){var name=admin.name||admin.email||'حسابي',list=roles(admin);return '<div class="header-account"><span class="header-avatar" data-header-photo aria-label="الصورة الشخصية"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" aria-hidden="true"><circle cx="12" cy="8" r="3.5"></circle><path d="M4 22v-2a8 8 0 0 1 16 0v2"></path></svg></span><div class="header-account-copy"><b dir="auto" title="'+esc(name)+'">'+esc(name)+'</b><div class="header-role-line">'+localized(root.SSMPDRoles.label(admin.role||list[0]||''),'header-primary-role')+(list.length>1?'<button type="button" id="header-roles-btn" dir="ltr" class="header-extra-roles" aria-label="عرض كل الأدوار" data-i18n-aria-label="'+encodeURIComponent('عرض كل الأدوار')+'" title="عرض كل الأدوار" data-i18n-title="'+encodeURIComponent('عرض كل الأدوار')+'">+'+(list.length-1)+'</button>':'')+'</div></div></div>';}
function label(tab,admin){var R=root.SSMPDRoles;if(tab==='reception_services'&&admin&&R.isNursingDayOnly&&R.isNursingDayOnly(admin))return 'تشغيل اليوم — التمريض';if(tab==='inventory'&&admin.inventory_assigned===false&&admin.inventory_supply_access)return 'طلب مستلزمات';if(tab==='accounting'&&!R.canModuleAction(admin,'accounting','view')&&R.canSeeTab(admin,'inventory'))return 'المخزن والجرد';return tabs[tab]||tab;}
function brand(tab,admin){return '<span class="brand-center">'+root.SSMPDI18n.textHtml((root.SSMPDBranchScope&&root.SSMPDBranchScope.brandName&&root.SSMPDBranchScope.brandName())||'مركز عيادات سونو التخصصية')+'</span><span class="brand-section">'+root.SSMPDI18n.textHtml(label(tab,admin))+'</span>';}
root.SSMPDUITitles={tabs:tabs,roles:roles,chips:chips,identity:identity,label:label,brand:brand};

(function loadAdministrativeAssistant(){
  if(root.__SSMPD_ADMIN_ASSISTANT_ASSETS_REQUESTED__)return;
  root.__SSMPD_ADMIN_ASSISTANT_ASSETS_REQUESTED__=true;
  var version='english-digits-20261122-1';
  ['assets/css/administrative-assistant.css','assets/css/administrative-assistant-center.css','assets/css/digital-team.css','assets/css/digital-team-chat.css','assets/css/digital-team-server-chat.css','assets/css/patient360.css'].forEach(function(href){var link=document.createElement('link');link.rel='stylesheet';link.href=href+'?v='+version;document.head.appendChild(link);});
  function addScript(src,onload){var s=document.createElement('script');s.src=src+'?v='+version;s.async=false;if(onload)s.onload=onload;document.head.appendChild(s);}
  addScript('assets/js/management/administrative-assistant.js',function(){
    addScript('assets/js/management/administrative-assistant-center.js');
    addScript('assets/js/sia-ui.js');
    addScript('assets/js/content/digital-team.js');
    addScript('assets/js/content/digital-team-chat.js');
    addScript('assets/js/content/digital-team-server-chat.js');
    addScript('assets/js/content/task-file-scan-summary.js');
    addScript('assets/js/patients/patient360.js?v=h-ecd15c7c9e38');
    addScript('assets/js/management/management-navigation.js');
  });
})();
})(window);
