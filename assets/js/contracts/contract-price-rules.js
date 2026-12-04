/* «سعر ثابت للمجموعة» shows only when the server says can_fixed (migration 20261128240000).
   SSMPD — قواعد تسعير عقد الجهة بالمجموعات + المصاريف الإدارية (RPC: contract_price_rules_contract / _command / _preview).
   Opened from «ملف جهة التعاقد» → «قواعد التسعير» on a contract row. Read-only for roles without can_edit (the server refuses them). */
(function () {
  "use strict";
  var T = window.SSMPDToast;
  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function num(v) { return Number(v || 0).toLocaleString("en-US", { maximumFractionDigits: 2 }); }
  function rpc(name, args) {
    return window.SSMPDDb.client.rpc(name, args).then(function (r) { if (r.error) throw r.error; return r.data; });
  }
  function toast(msg, kind) { if (T && T.show) T.show(msg, kind); }

  function sourceOptions(lists, rule, canFixed) {
    var cur = !rule ? "" : rule.source === "center" ? "center" : rule.source === "fixed" ? "fixed" : "list:" + rule.source_list_id;
    var opts = [["", "— مش في العقد —"]].concat(canFixed || cur === "fixed" ? [["fixed", "سعر ثابت للمجموعة كلها"]] : []).concat([["center", "سعر سونو (لايحة المركز)"]]).concat(lists.map(function (l) {
      return ["list:" + l.id, l.name + (l.status === "draft" ? " (مسودة)" : "")];
    }));
    return opts.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (o[0] === cur ? " selected" : "") + ">" + esc(o[1]) + "</option>"; }).join("");
  }

  function rowHtml(g, rule, lists, canEdit, canFixed) {
    var dis = canEdit ? "" : " disabled";
    return '<tr data-group="' + esc(g.code) + '"><td><b>' + esc(g.name_ar) + '</b><div style="font-size:11px;color:var(--c-muted);">' + num(g.services) + " خدمة</div></td>" +
      '<td><select data-f="source"' + dis + ">" + sourceOptions(lists, rule, canFixed) + "</select></td>" +
      '<td><div data-pct-box' + (rule && rule.source === "fixed" ? " hidden" : "") + '><input data-f="pct" type="number" step="0.5" min="-100" max="1000" style="width:90px" value="' + esc(rule ? Number(rule.adjust_percent) : 0) + '"' + dis + '><div style="font-size:11px;color:var(--c-muted);">سالب = خصم</div></div>' +
      '<div data-fixed-box' + (rule && rule.source === "fixed" ? "" : " hidden") + '><input data-f="fixed" type="number" min="1" step="1" style="width:100px" aria-label="السعر الثابت (ج.م)" value="' + esc(rule && rule.fixed_price ? Number(rule.fixed_price) : "") + '"' + dis + '><div style="font-size:11px;color:var(--c-muted);">ج.م لكل خدمة في المجموعة</div></div></td>' +
      '<td><select data-f="round"' + dis + ">" + [["0.01", "من غير تقريب"], ["1", "لأقرب 1 ج"], ["5", "لأقرب 5 ج"], ["10", "لأقرب 10 ج"]].map(function (o) {
        var cur = rule ? String(Number(rule.rounding)) : "5"; return '<option value="' + o[0] + '"' + (String(Number(o[0])) === cur ? " selected" : "") + ">" + o[1] + "</option>";
      }).join("") + "</select></td>" +
      (canEdit ? '<td style="white-space:nowrap"><button class="btn sm" data-act="save">حفظ</button>' + (rule ? ' <button class="btn ghost sm" data-act="delete">شيل القاعدة</button>' : "") + "</td>" : "") + "</tr>";
  }

  function open(contractId, opts) {
    opts = opts || {};
    var bd = document.createElement("div"); bd.className = "modal-backdrop"; bd.setAttribute("data-contract-price-rules", "");
    bd.innerHTML = '<div class="modal" style="max-width:900px;"><div class="modal-head"><h3>قواعد تسعير العقد</h3><button class="modal-close" aria-label="قفل">×</button></div><div data-body>جاري التحميل…</div></div>';
    document.body.appendChild(bd);
    function close() { bd.remove(); if (opts.onClose) opts.onClose(); }
    bd.querySelector(".modal-close").onclick = close;
    bd.onclick = function (e) { if (e.target === bd) close(); };
    bd.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
    var body = bd.querySelector("[data-body]");
    var services = null;

    function load() {
      return rpc("contract_price_rules_contract", { p_contract: contractId }).then(function (d) {
        var rules = {}; (d.rules || []).forEach(function (r) { rules[r.group_code] = r; });
        var canEdit = !!d.can_edit, lists = d.lists || [];
        var c = d.contract || {};
        body.innerHTML =
          '<p style="margin-top:0">' + esc(c.entity_name || "") + ' — كل مجموعة بتاخد سعرها من المصدر ± النسبة. الخدمة اللي ليها سعر ثابت في لايحة الجهة نفسها بتفضل بسعرها. المجموعة من غير قاعدة = «مش في العقد» والاستقبال هيأكد.</p>' +
          (d.unmapped_services ? '<p class="status-pill revision" style="display:inline-block">فيه ' + num(d.unmapped_services) + " خدمة لسه مش مربوطة بمجموعة — هتطلع «مش في العقد» لأي جهة ليها قواعد</p>" : "") +
          '<div style="overflow:auto"><table><thead><tr><th>المجموعة</th><th>مصدر السعر</th><th>النسبة %</th><th>التقريب</th>' + (canEdit ? "<th></th>" : "") + "</tr></thead><tbody>" +
          (d.groups || []).map(function (g) { return rowHtml(g, rules[g.code], lists, canEdit, !!d.can_fixed); }).join("") + "</tbody></table></div>" +
          '<div class="section"><h4>المصاريف الإدارية</h4><div style="display:flex;gap:8px;align-items:end;flex-wrap:wrap"><div class="field" style="margin:0"><label>نسبة من قيمة المطالبة %</label><input id="cpr-fee" type="number" min="0" max="100" step="0.5" value="' + esc(Number(c.admin_fee_percent || 0)) + '"' + (canEdit ? "" : " disabled") + "></div>" +
          (canEdit ? '<button class="btn sm" id="cpr-fee-save">حفظ المصاريف</button>' : "") + '</div><p style="font-size:12px;color:var(--c-muted)">بتتحسب في المطالبة كاقتراح في طلب التخفيض التعاقدي، ومش بتتخصم لوحدها.</p></div>' +
          '<div class="section"><h4>جرّب سعر خدمة</h4><div style="display:flex;gap:8px;align-items:end;flex-wrap:wrap"><div class="field" style="margin:0;min-width:280px"><label>الخدمة</label><select id="cpr-service"><option value="">اختار خدمة…</option></select></div><button class="btn ghost sm" id="cpr-try">احسب</button></div><div id="cpr-result" style="margin-top:8px"></div></div>';

        body.querySelectorAll("tr[data-group]").forEach(function (tr) {
          var code = tr.getAttribute("data-group");
          var save = tr.querySelector('[data-act="save"]'), del = tr.querySelector('[data-act="delete"]'), srcSel = tr.querySelector('[data-f="source"]');
          srcSel.addEventListener("change", function () { var f = srcSel.value === "fixed"; tr.querySelector("[data-pct-box]").hidden = f; tr.querySelector("[data-fixed-box]").hidden = !f; tr.querySelector('[data-f="round"]').disabled = f || !canEdit; });
          if (save) save.onclick = function () {
            var src = tr.querySelector('[data-f="source"]').value, pct = Number(tr.querySelector('[data-f="pct"]').value || 0), round = Number(tr.querySelector('[data-f="round"]').value), fixed = Number(tr.querySelector('[data-f="fixed"]').value || 0);
            if (src === "fixed" && !(fixed > 0)) return toast("اكتب السعر الثابت للمجموعة", "error");
            var p;
            if (!src) { if (!rules[code]) return toast("المجموعة دي أصلاً مش في العقد"); p = rpc("contract_price_rules_command", { p_action: "delete_rule", p_payload: { contract_id: contractId, group_code: code } }); }
            else if (src === "fixed") p = rpc("contract_price_rules_command", { p_action: "set_rule", p_payload: { contract_id: contractId, group_code: code, source: "fixed", source_list_id: null, fixed_price: fixed, adjust_percent: 0, rounding: 0.01 } });
            else p = rpc("contract_price_rules_command", { p_action: "set_rule", p_payload: { contract_id: contractId, group_code: code, source: src === "center" ? "center" : "list", source_list_id: src === "center" ? null : src.slice(5), adjust_percent: pct, rounding: round } });
            save.disabled = true;
            p.then(function () { toast("اتحفظت قاعدة المجموعة"); return load(); }).catch(function (e) { save.disabled = false; toast("خطأ: " + e.message, "error"); });
          };
          if (del) del.onclick = function () {
            del.disabled = true;
            rpc("contract_price_rules_command", { p_action: "delete_rule", p_payload: { contract_id: contractId, group_code: code } })
              .then(function () { toast("اتشالت القاعدة — المجموعة بقت «مش في العقد»"); return load(); })
              .catch(function (e) { del.disabled = false; toast("خطأ: " + e.message, "error"); });
          };
        });
        var feeBtn = body.querySelector("#cpr-fee-save");
        if (feeBtn) feeBtn.onclick = function () {
          feeBtn.disabled = true;
          rpc("contract_price_rules_command", { p_action: "set_admin_fee", p_payload: { contract_id: contractId, admin_fee_percent: Number(body.querySelector("#cpr-fee").value || 0) } })
            .then(function () { toast("اتحفظت المصاريف الإدارية"); return load(); })
            .catch(function (e) { feeBtn.disabled = false; toast("خطأ: " + e.message, "error"); });
        };
        var sel = body.querySelector("#cpr-service");
        (services ? Promise.resolve(services) : window.SSMPDDb.listPricingServices()).then(function (rows) {
          services = (rows || []).filter(function (s) { return s.active !== false; });
          sel.insertAdjacentHTML("beforeend", services.map(function (s) { return '<option value="' + esc(s.id) + '">' + esc(s.name) + (s.code ? " — " + esc(s.code) : "") + "</option>"; }).join(""));
          if (window.SSMPDSelectSearch) window.SSMPDSelectSearch.scan(body);
        }).catch(function () {});
        body.querySelector("#cpr-try").onclick = function () {
          var out = body.querySelector("#cpr-result");
          if (!sel.value) return toast("اختار خدمة الأول", "error");
          rpc("contract_price_rules_preview", { p_contract: contractId, p_service: sel.value }).then(function (r) {
            if (!r.ok) { out.innerHTML = '<span class="status-pill revision">' + esc(r.message) + "</span>"; return; }
            var x = r.result || {};
            out.innerHTML = "<b>" + num(x.price) + " ج.م</b> — " + esc(x.reason || "") + (x.source_price != null ? " (المصدر " + num(x.source_price) + " ج.م)" : "") + (x.coverage ? " · تغطية الجهة " + num(x.coverage) + "%" : "");
          }).catch(function (e) { toast("خطأ: " + e.message, "error"); });
        };
      }).catch(function (e) { body.innerHTML = "<p>" + esc(e.message) + "</p>"; });
    }
    load();
    return bd;
  }

  window.SSMPDContractPriceRules = { open: open };
})();
