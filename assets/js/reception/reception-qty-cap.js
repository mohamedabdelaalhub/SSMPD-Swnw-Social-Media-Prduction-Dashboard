/* «عدد الخدمة» limit per service (owner 2026-12-10 «الحالة دي عملت ١٥٣ نبضة، مش راضي يعمل الكمية أكتر من ٩٩ نبضة», mig 20261210990000).
   A laser pulse service (clinic_reception.laser_pulse_services — the list the laser counter already uses) takes up to 9999; every other
   service keeps 1–99. The server decides (trigger appointment_quantity_cap); this only tells the booking / arrival windows the limit.
   Until the codes arrive — or if the RPC is missing (before the migration) — the limit is 99, exactly as before. */
(function (w) {
  'use strict';
  var cache = {};
  function load(ws) {
    if (!ws) return Promise.resolve(null);
    if (cache[ws]) return cache[ws].p;
    var c = w.SSMPDDb && w.SSMPDDb.client, entry = { codes: null };
    entry.p = (c && typeof c.rpc === 'function' ? Promise.resolve(c.rpc('clinic_reception_quantity_caps', { p_workspace: ws })) : Promise.resolve({ data: null }))
      .then(function (r) { if (r && r.error) throw r.error; var d = r && r.data; entry.codes = d && d.pulse_codes || []; entry.pulseMax = +(d && d.pulse_max) || 99; entry.max = +(d && d.max) || 99; return entry; })
      .catch(function () { delete cache[ws]; return null; });
    cache[ws] = entry;
    return entry.p;
  }
  function max(ws, code) {
    var e = cache[ws];
    if (!e || !e.codes || !code) return 99;
    return e.codes.indexOf(code) >= 0 ? (e.pulseMax || 9999) : (e.max || 99);
  }
  w.SSMPDQtyCap = { load: load, max: max, _cache: cache };
})(window);
