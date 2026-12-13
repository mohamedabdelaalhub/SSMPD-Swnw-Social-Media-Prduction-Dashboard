/* Mock-up state switcher: ?s=<state> shows [data-s~=state] blocks, hides [data-x~=state]; ?mk=0 hides the numbered markers. */
(function () {
  var q = new URLSearchParams(location.search), s = q.get('s') || document.body.dataset.default || 'normal';
  document.documentElement.dataset.s = s;
  if (q.get('mk') !== '0') document.body.classList.add('mk-on');
  document.querySelectorAll('[data-s]').forEach(function (e) { e.hidden = e.dataset.s.split(' ').indexOf(s) < 0; });
  document.querySelectorAll('[data-x]').forEach(function (e) { if (e.dataset.x.split(' ').indexOf(s) >= 0) e.hidden = true; });
  document.querySelectorAll('[data-m]').forEach(function (e) { e.textContent = window.SSMPDMoney.format(e.dataset.m, { unit: 'ج.م' }); });
})();
