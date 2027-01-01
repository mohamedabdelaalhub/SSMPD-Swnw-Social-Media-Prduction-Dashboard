/* SSMPD — الدخول والخروج عبر Supabase Auth */
(function () {
  "use strict";

  var client = window.SSMPDDb.client;

  function isNetworkError(err) {
    var m = String(err && err.message || err || "");
    return /Failed to fetch|NetworkError|Load failed|fetch failed|network request failed/i.test(m);
  }

  function retryNetwork(work, attempts, delayMs) {
    attempts = Math.max(1, attempts || 1);
    delayMs = delayMs || 450;
    return Promise.resolve().then(work).catch(function (err) {
      if (!isNetworkError(err) || attempts <= 1) throw err;
      return new Promise(function (resolve) { setTimeout(resolve, delayMs); })
        .then(function () { return retryNetwork(work, attempts - 1, Math.min(delayMs * 1.7, 1400)); });
    });
  }

  var Auth = {
    currentUser: null,   // { id, email }
    currentAdmin: null,  // صف من جدول admins { id, name, role, active }

    signIn: function (email, password) {
      return retryNetwork(function () {
        return window.SSMPDTurnstile.token().then(function (ct) {
          return client.auth.signInWithPassword({ email: email, password: password, options: { captchaToken: ct } });
        })
          .then(function (res) {
            if (res.error) throw res.error;
            return res.data;
          });
      }, 3, 400);
    },

    signUp: function (email, password, name) {
      return retryNetwork(function () {
        return window.SSMPDTurnstile.token().then(function (ct) {
          return client.auth.signUp({
          email: email, password: password,
          options: { data: { name: name }, captchaToken: ct }
        });
        }).then(function (res) {
          if (res.error) throw res.error;
          return res.data;
        });
      }, 3, 400);
    },

    signOut: function () {
      var M = window.SSMPDModRequest, go = function () { return client.auth.signOut(); };   // the phone notification stops with the session (ask-push.js)
      return M && M.signingOut ? M.signingOut().then(go, go) : go();
    },

    getSession: function () {
      return retryNetwork(function () {
        return client.auth.getSession().then(function (res) {
          if (res.error) throw res.error;
          return res.data.session;
        });
      }, 2, 300);
    },

    // بيحط .roles (الرول الأساسي + أي أدوار إضافية من admin_extra_roles) على صف
    // الأدمن — كل كود الصلاحيات في الواجهة (roles.js وما بعده) بيقرا من هنا.
    // لو جدول admin_extra_roles مش موجود لسه (تحديث SQL ما اتشغّلش)، بيتجاهل
    // بهدوء ويرجع بس [row.role] (نفس السلوك القديم قبل تعدد الأدوار).
    _attachRoles: function (row) {
      if (!row) return row;
      // speed (owner 2026-12-16, checklist item 12): the two inventory checks don't depend on the roles, so they start now, side by
      // side with the roles read, instead of one after the other after it (2 round trips less on every open). Same calls, same values,
      // same «false» on any error, written onto the row at the same point as before. Nothing about what anyone can see changes.
      var hasRpc = typeof client.rpc === 'function';
      var invP = hasRpc ? Promise.resolve().then(function(){return client.rpc('inventory_my_access');}).then(function(r){return !!r&&!r.error&&r.data===true;},function(){return false;}) : null;
      var supP = hasRpc ? Promise.resolve().then(function(){return client.rpc('inventory_supply_my_access');}).then(function(x){return !!x&&!x.error&&x.data===true;},function(){return false;}) : null;
      return retryNetwork(function () { return window.SSMPDDb.listAdminExtraRoles(row.id); }, 2, 350).then(function (extra) {
        var set = {}; set[row.role] = true;
        (extra || []).forEach(function (r) { set[r.role] = true; });
        row.extra_roles = (extra || []).map(function (r) { return r.role; });
        row.roles = Object.keys(set);
        if(!row.roles.some(function(role){return role==='accountant'||role==='financial_manager';}) || typeof window.SSMPDDb.listModulePermissions!=='function'){row.module_permissions=[];return row;}
        return retryNetwork(function(){ return window.SSMPDDb.listModulePermissions(row.id); }, 2, 350)
          .then(function(rows){row.module_permissions=rows||[];return row;},function(){row.module_permissions=[];return row;});
      }).catch(function () {
        row.extra_roles = [];
        row.roles = [row.role];
        row.module_permissions=[];
        return row;
      }).then(function(result){
        if(!hasRpc)return result;
        // «الأسئلة والقرارات»: is this THE deciding account? Asked for a super admin only; any error = no tab (the server refuses the calls anyway)
        var decP=result.roles.indexOf('super_admin')!==-1?Promise.resolve().then(function(){return client.rpc('claude_decisions_allowed');}).then(function(x){return !!x&&!x.error&&x.data===true;},function(){return false;}):false;
        return Promise.all([invP,supP,decP]).then(function(v){result.questions_decider=v[2];result.inventory_assigned=v[0];result.inventory_supply_access=v[1];return result;});
      });
    },

    // يجيب صف admins المرتبط بالمستخدم الحالي، ويتأكد إنه مفعّل.
    // لو أول مرة يدخل فيها بعد التسجيل، وصفه لسه معلّق (user_id فاضي —
    // اتضاف بالإيميل بس من السوبر أدمن قبل ما يعمل حساب)، بنربطه تلقائياً هنا.
    loadCurrentAdmin: function (userId, email) {
      return retryNetwork(function () { return window.SSMPDDb.getMyAdminRow(userId); }, 3, 450).then(function (row) {
        if (row) {
          if (!row.active) throw new Error("INACTIVE");
          return Auth._attachRoles(row).then(function (withRoles) {
            Auth.currentAdmin = withRoles;
            return withRoles;
          });
        }
        if (!email) throw new Error("NOT_INVITED");
        return retryNetwork(function () { return window.SSMPDDb.getPendingInviteByEmail(email); }, 3, 450).then(function (invite) {
          if (!invite) throw new Error("NOT_INVITED");
          return retryNetwork(function () { return window.SSMPDDb.claimInvite(invite.id, userId); }, 3, 450).then(function (claimed) {
            if (!claimed.active) throw new Error("INACTIVE");
            return Auth._attachRoles(claimed).then(function (withRoles) {
              Auth.currentAdmin = withRoles;
              return withRoles;
            });
          });
        });
      });
    },

    changePassword: function (newPassword) {
      return client.auth.updateUser({ password: newPassword }).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    },

    // "نسيت كلمة السر؟" في شاشة الدخول — بيبعت لينك استرجاع للإيميل (لو مسجل
    // عندنا). الرابط بيرجّع المستخدم لنفس صفحة الداشبورد، وSupabase بينشئ
    // جلسة مؤقتة تلقائياً وبيطلق حدث "PASSWORD_RECOVERY" — مضبوط في app.js
    // إنه يفتح مودال "تغيير كلمة السر" الموجود بالفعل تلقائياً.
    resetPasswordForEmail: function (email) {
      var redirectTo = window.location.href.split("#")[0].split("?")[0];
      return retryNetwork(function () {
        return window.SSMPDTurnstile.token().then(function (ct) {
          return client.auth.resetPasswordForEmail(email, { redirectTo: redirectTo, captchaToken: ct });
        }).then(function (res) {
          if (res.error) throw res.error;
          return res.data;
        });
      }, 3, 400);
    },

    onAuthChange: function (cb) {
      client.auth.onAuthStateChange(function (event, session) {
        cb(event, session);
      });
    }
  };

  window.SSMPDAuth = Auth;
})();



