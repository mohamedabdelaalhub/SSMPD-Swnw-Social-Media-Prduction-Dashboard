/* لوحة مؤشرات الاستثمار على سيرفر الداشبورد (/sono-dashboard/) — بوابة الجلسة المشتركة.
   اللوحة بقت على نفس الـorigin (dashboard.swnwclinics.com) ونفس القاعدة (api.swnwclinics.com) زي الداشبورد الرئيسي،
   فـsupabase-js بيقرا نفس مفتاح الجلسة الافتراضي في localStorage: sb-<أول جزء من اسم سيرفر القاعدة>-auth-token
   (يعني sb-api-auth-token). ممنوع تمرير storageKey مخصص في createClient جوه اللوحة — لازم يفضل الافتراضي.
   لو مفيش جلسة: بنحوّل لصفحة دخول الداشبورد الرئيسي (اللي فيها تحقق الأمان/الكابتشا) ومعاها ?next= علشان يرجع هنا.
   الملف ده لازم يتحمّل في <head> بعد config.js وقبل أي سكريبت تاني للوحة. */
(function () {
  "use strict";
  var LOGIN_MARK = "ssmpdSonoLoginRedirect";
  function storageKey() {
    var cfg = window.SONO_CONFIG || window.SSMPD_CONFIG || window.CONFIG || {};
    var url = (cfg.supabase && cfg.supabase.url) || cfg.SUPABASE_URL || cfg.supabaseUrl || cfg.url || "https://api.swnwclinics.com";
    try { return "sb-" + new URL(url).hostname.split(".")[0] + "-auth-token"; } catch (e) { return "sb-api-auth-token"; }
  }
  function hasSession() {
    try {
      var raw = localStorage.getItem(storageKey());
      if (!raw) return false;
      var s = JSON.parse(raw);
      // التوكن المنتهي مع refresh_token لسه صالح — supabase-js هيجدده لوحده
      return !!(s && (s.refresh_token || (s.currentSession && s.currentSession.refresh_token)));
    } catch (e) { return false; }
  }
  function loginUrl() {
    var here = location.pathname + location.search + location.hash;
    var i = location.pathname.indexOf("/sono-dashboard/");
    var base = i >= 0 ? location.pathname.slice(0, i) : "";
    var next = i >= 0 ? location.pathname.slice(i) + location.search + location.hash : "/sono-dashboard/";
    return { url: base + "/?next=" + encodeURIComponent(next), here: here };
  }
  function goLogin() {
    var t = loginUrl();
    try {
      // حماية من اللف: لو اتحولنا للدخول من أقل من 20 ثانية ورجعنا من غير جلسة، منلفّش تاني
      var last = Number(sessionStorage.getItem(LOGIN_MARK) || 0);
      if (Date.now() - last < 20000) return false;
      sessionStorage.setItem(LOGIN_MARK, String(Date.now()));
    } catch (e) {}
    location.replace(t.url);
    return true;
  }
  window.SSMPDSonoSession = { storageKey: storageKey, hasSession: hasSession, loginUrl: function () { return loginUrl().url; }, goLogin: goLogin };
  if (!hasSession()) goLogin();
  else { try { sessionStorage.removeItem(LOGIN_MARK); } catch (e) {} }
})();
