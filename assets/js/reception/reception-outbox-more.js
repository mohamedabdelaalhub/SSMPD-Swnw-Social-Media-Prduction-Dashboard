/* «تحميل رسائل أقدم» in «المتابعة والتواصل» (owner 2026-12-10 «تحميل المزيد», mig 20261210970000).
   The reception snapshot now carries only the messages that matter for the period (messages about an appointment in the period,
   the last 14 days before it, and drafts whose appointment is not long past) plus outbox_older = how many others exist. This button pages the older ones in
   (public.clinic_reception_outbox_more, same access check as the snapshot) and appends them to the same table — nothing is lost.
   It shows only while outbox_older > 0, so before the migration (no outbox_older key) the section is exactly as it was. */
(function (w) {
  'use strict';
  var PAGE = 200, busy = false;
  function rpc(name, args) {
    var client = w.SSMPDDb && w.SSMPDDb.client;
    if (!client || typeof client.rpc !== 'function') return Promise.reject(new Error('الاتصال بالسيرفر مش جاهز'));
    return Promise.resolve(client.rpc(name, args)).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function older(d) { var n = +(d && d.outbox_older); return n > 0 ? n : 0; }
  function more(c) {
    var d = c.data; if (busy || !older(d)) return Promise.resolve(false);
    busy = true;
    var b = c.host && c.host.querySelector && c.host.querySelector('[data-rx-action="outbox-more"]'); if (b) b.disabled = true;
    var off = d.__outboxMore || 0;
    return rpc('clinic_reception_outbox_more', { p_workspace: c.workspace, p_from: c.from, p_to: c.to, p_offset: off, p_limit: PAGE }).then(function (r) {
      if (c.data !== d) return false;
      var rows = (r && r.rows) || [], have = {};
      (d.outbox || []).forEach(function (x) { have[x.id] = 1; });
      d.outbox = (d.outbox || []).concat(rows.filter(function (x) { return x && !have[x.id]; }));
      d.__outboxMore = off + rows.length;
      d.outbox_older = r && r.remaining != null ? +r.remaining : Math.max(0, older(d) - rows.length);
      if (typeof c.act === 'function') c.act('rv-redraw');
      return true;
    }).catch(function (e) {
      if (b) b.disabled = false;
      w.alert((e && e.message) || 'تعذر تحميل الرسائل الأقدم');
      return false;
    }).then(function (x) { busy = false; return x; });
  }
  function install() {
    var base = w.SSMPDReceptionModules; if (!base) { setTimeout(install, 150); return; }
    if (base.__outboxMoreWrapped) return;
    var wrapped = {}; Object.keys(base).forEach(function (k) { wrapped[k] = base[k]; });
    wrapped.panel = function (section, c) {
      var h = base.panel ? base.panel(section, c) : '';
      if (section !== 'followup' || !c || !older(c.data)) return h;
      return h + '<div class="rx-actions" data-rx-outbox-more>' + c.btn('outbox-more', '', 'تحميل رسائل أقدم (' + String(older(c.data)) + ')') +
        '</div><p class="rx-guide-tip">ظاهر هنا رسائل مواعيد الفترة، ورسائل آخر 14 يوم قبلها، والمسودات اللي مواعيدها لسه ماعدّتش. الأقدم (ومنه مسودات مواعيد عدّت من زمان) بيتحمّل بالزرار ويتعتمد من نفس الجدول.</p>';
    };
    wrapped.act = function (action, id, c) {
      if (action === 'outbox-more') { more(c); return true; }
      return base.act ? base.act(action, id, c) : false;
    };
    wrapped.__outboxMoreWrapped = true; w.SSMPDReceptionModules = wrapped;
  }
  w.SSMPDReceptionOutboxMore = { more: more, _install: install };
  install();
})(window);
