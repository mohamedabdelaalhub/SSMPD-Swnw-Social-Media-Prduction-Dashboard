/* SSMPD — جهات التعاقد: ملف جهة، عقود، متابعة، مرضى وإيراد موثق من الفواتير. */
(function () {
  "use strict";
  var T = window.SSMPDToast;
  var TYPES = { school: "مدرسة", nursery: "حضانة", center: "مركز", clinic: "عيادة", other: "أخرى" };
  var STATUSES = { negotiating: "قيد التفاوض", active: "تم التعاقد", suspended: "معلّق", expired: "منتهي", rejected: "مرفوض" };
  var ACTIVITY = { call: "اتصال", meeting: "اجتماع", whatsapp: "واتساب", email: "بريد", note: "ملاحظة" };
  var CATEGORIES = { cash: "تعاقدات كاش", doctor_referrals: "تحويلات الأطباء", insurance: "شركات التأمين", petroleum: "شركات بترول", unions: "النقابات", government: "جهات حكومية", international: "تعاقدات دولية", medical_tourism: "سياحة علاجية" };
  var selectedCategory = "cash";
  var me;
  var openGroups = {};

  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\"/g, "&quot;"); }
  function date(v) { return v ? new Date(v).toLocaleDateString("ar-EG-u-nu-latn", { year: "numeric", month: "short", day: "numeric" }) : "—"; }
  // «فصل الأرقام المالية» (2026-12-01): the server sends NULL money to a role outside the finance roles (contract manager: percentages only) → «—».
  function money(v) { if (v === null || v === undefined) return "—"; return window.SSMPDMoney.format(v, { unit: "ج.م" }); }
  function moneyHidden(rows, k) { return !!(rows && rows.length) && rows.every(function (r) { return r[k] === null || r[k] === undefined; }); }
  function today() { return new Date().toISOString().slice(0, 10); }
  function statusPill(s) { var c = s === "active" ? "approved" : s === "negotiating" ? "approval" : s === "rejected" ? "revision" : "draft"; return '<span class="status-pill ' + c + '">' + (STATUSES[s] || s || "بدون عقد") + "</span>"; }

  function tr(text) { return window.SSMPDI18n ? window.SSMPDI18n.t(text) : text; }
  function label(text) { return window.SSMPDI18n ? window.SSMPDI18n.textHtml(text) : esc(text); }

  /* The database lets finance accounts (accountant / financial manager) read entities but not create or change them (RLS «finance restrict create»;
     live dry-run 2026-11-25: insert refused, update = 0 rows). «إضافة جهة» and suspend/delete are hidden for them; contract edit/activation keeps its own rules. */
  function financeOnly(){var R=window.SSMPDRoles,a=window.SSMPDAuth.currentAdmin;return !!(R.isControlledFinance&&R.isControlledFinance(a))&&!(R.hasRole&&R.hasRole(a,'contract_manager'));}
  function entityWrite(action){return window.SSMPDRoles.canModuleAction(window.SSMPDAuth.currentAdmin,'contracting_entities',action)&&!(action==='create'&&financeOnly());}
  function applyPermissions(root){var R=window.SSMPDRoles,a=window.SSMPDAuth.currentAdmin;[['create','#ce-new,#ced-add,#ced-link'],['update','[data-edit-contract],[data-upload-contract]']].forEach(function(pair){if(!entityWrite(pair[0]))root.querySelectorAll(pair[1]).forEach(function(el){el.hidden=true;el.disabled=true;el.onclick=null;});});if(!entityWrite('create'))root.querySelectorAll('#ced-note,#ced-type,#ced-follow').forEach(function(el){el.disabled=true;});}
  function canSuspend(){return window.SSMPDRoles.isControlledFinance(window.SSMPDAuth.currentAdmin)?!financeOnly()&&window.SSMPDRoles.canModuleAction(window.SSMPDAuth.currentAdmin,'contracting_entities','update'):canDelete();}
  function canDelete() { var R=window.SSMPDRoles,a=window.SSMPDAuth.currentAdmin; return R.canDeleteContractingEntity(a)&&!financeOnly(); }
  // تفعيل العقد: السوبر أدمن أو المدير المالي أو صاحب صلاحية «تفعيل العقود»، والبنود وصورة العقد اختيارية (المالك 2026-11-23)
  function canActivate() { return !!(window.SSMPDRoles.canActivateContracts && window.SSMPDRoles.canActivateContracts(window.SSMPDAuth.currentAdmin)); }
  function statusOptions(current) { return Object.keys(STATUSES).filter(function (k) { return k !== "active" || k === current || canActivate(); }).map(function (k) { return '<option value="' + k + '"' + (k === current ? " selected" : "") + '>' + STATUSES[k] + '</option>'; }).join(""); }
  function activateContract(contractId, button, done) {
    button.disabled = true; button.textContent = "جارٍ التفعيل…";
    window.SSMPDDb.activateContractingEntityContract(contractId).then(function (r) {
      var list = r && r.price_list;
      T.show(list === "needs_approval" ? "تم تفعيل العقد. قائمة أسعاره لسه مستنية اعتماد المدير المالي أو السوبر أدمن" : list === "active" ? "تم تفعيل العقد واعتماد قائمة أسعاره" : list === "error" ? "تم تفعيل العقد. قائمة الأسعار لسه محتاجة مراجعة: " + (r.price_list_message || "") : "تم تفعيل العقد", list === "error" ? "error" : undefined);
      done();
    }).catch(function (e) { button.disabled = false; button.textContent = "تفعيل العقد"; T.show("تعذر تفعيل العقد: " + e.message, "error"); });
  }

  function suspendContracts(entityId, contracts, done, bd) {
    return Promise.all(contracts.map(function (c) {
      return window.SSMPDDb.updateContractingEntityContract(c.id, entityId, { status: "suspended" });
    })).then(function () { if (bd) bd.remove(); T.show(tr("تم تعليق التعاقد")); done(); })
      .catch(function (e) { T.show(tr(e && e.code === "PGRST116" ? "التعاقد ماتعلّقش — حسابك مش مسموح له يعدّل التعاقد ده" : e.message), "error"); });
  }

  function suspendEntity(entityId, done) {
    if (!canSuspend()) return T.show(tr("التعليق متاح للسوبر أدمن والمدير فقط"), "error");
    window.SSMPDDb.getContractingEntityDetails(entityId).then(function (d) {
      var open = d.contracts.filter(function (c) { return c.status === "active" || c.status === "negotiating"; });
      if (!open.length) return T.show(tr("لا توجد عقود سارية لتعليقها"), "error");
      if (open.length === 1) return suspendContracts(entityId, open, done);
      var rows = open.map(function (c, i) {
        return '<div style="display:flex;justify-content:space-between;gap:8px;align-items:center;padding:8px 0;border-bottom:1px solid var(--c-border);"><span>' + statusPill(c.status) + " " + date(c.start_date) + " — " + date(c.end_date) + '</span><button class="btn ghost sm" data-one="' + i + '">' + label("تعليق هذا العقد") + "</button></div>";
      }).join("");
      var bd = modal(label("تعليق التعاقد"), "<p>" + label("للجهة أكثر من عقد ساري. اختر عقدًا بعينه أو علّق كل العقود.") + "</p>" + rows +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:14px;"><button class="btn ghost" id="ced-s-cancel">' + label("إلغاء") + '</button><button class="btn danger-btn" id="ced-s-all">' + label("تعليق كل العقود") + "</button></div>");
      bd.querySelector("#ced-s-cancel").onclick = function () { bd.remove(); };
      bd.querySelector("#ced-s-all").onclick = function () { this.disabled = true; suspendContracts(entityId, open, done, bd); };
      bd.querySelectorAll("[data-one]").forEach(function (b) { b.onclick = function () { b.disabled = true; suspendContracts(entityId, [open[Number(b.getAttribute("data-one"))]], done, bd); }; });
    }).catch(function (e) { T.show(tr(e.message), "error"); });
  }

  function openDelete(entity, done) {
    if (!canDelete()) return T.show(tr("الحذف متاح للسوبر أدمن والمدير فقط"), "error");
    var bd = modal(label("حذف جهة التعاقد"), '<p>' + label('هل تريد حذف هذه الجهة؟') + ' <b>' + esc(entity.name) + '</b></p><p>' + label('يشمل الحذف العقود وبيانات التواصل والمتابعة. الجهة المرتبطة بمرضى أو زيارات لا يمكن حذفها.') + '</p><div style="display:flex;gap:8px;flex-wrap:wrap;"><button class="btn ghost" id="ced-cancel">' + label("إلغاء") + '</button><button class="btn danger-btn" id="ced-confirm">' + label("تأكيد الحذف") + '</button></div>');
    bd.querySelector("#ced-cancel").onclick = function () { bd.remove(); };
    bd.querySelector("#ced-confirm").onclick = function () {
      var button = this;
      if (button.disabled) return;
      if (!canDelete()) return T.show(tr("الحذف متاح للسوبر أدمن والمدير فقط"), "error");
      button.disabled = true; button.textContent = tr("جارٍ الحذف…");
      window.SSMPDDb.deleteContractingEntity(entity.id).then(function () {
        bd.remove(); T.show(tr("تم حذف جهة التعاقد")); done();
      }).catch(function (e) {
        button.disabled = false; button.textContent = tr("تأكيد الحذف");
        T.show(tr(e.message), "error");
      });
    };
  }

  function render(container) {
    if(window.SSMPDContractPrices && window.SSMPDContractPrices.can() && !window.SSMPDRoles.canModuleAction(window.SSMPDAuth.currentAdmin,"contracting_entities","view")){window.SSMPDContractPrices.render(container,"all");return;}
    if(!window.SSMPDRoles.canModuleAction(window.SSMPDAuth.currentAdmin,"contracting_entities","view")){container.innerHTML="<p>ليس لديك صلاحية عرض جهات التعاقد.</p>";return;}
    me = window.SSMPDAuth.currentAdmin;
    container.innerHTML = '<div id="ce-view"><div class="loading">بيحمّل جهات التعاقد…</div></div>';
    load(container);
  }

  function load(container) {
    if(container._ceFile&&container._ceFile.isConnected&&container._ceRefresh){container._ceRefresh().catch(function(){});return;}
    if(window.SSMPDContractNavigation){window.SSMPDContractNavigation.render(container,{categories:CATEGORIES,statuses:STATUSES,selectCategory:function(key){selectedCategory=key==='all'?'cash':key;},create:function(){openCreate(container);},open:function(id){openDetails(id,container);}});return;}
    if(selectedCategory==="center"){container.querySelector("#ce-view").innerHTML='<div class="section"><button class="btn ghost" id="ce-back">العودة إلى جهات التعاقد</button></div><div id="ce-price-host"></div>';container.querySelector("#ce-back").onclick=function(){selectedCategory="cash";load(container);};window.SSMPDContractPrices.render(container.querySelector("#ce-price-host"),"center");return;}
    window.SSMPDDb.listContractingEntities().then(function (rows) {
      rows = rows || [];
      var allRows = rows;
      rows = rows.filter(function (r) { return (r.category || "cash") === selectedCategory; });
      var categoryTabs = '<div class="section"><div role="group" aria-label="تصنيفات جهات التعاقد" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(110px,1fr));gap:10px;">' + Object.keys(CATEGORIES).map(function (key) {
        var count = allRows.filter(function (r) { return (r.category || "cash") === key; }).length;
        return '<button type="button" class="btn ' + (key === selectedCategory ? '' : 'ghost') + '" data-ce-category="' + key + '" aria-pressed="' + (key === selectedCategory) + '" style="' + (key === selectedCategory ? 'background:var(--c-primary,#0F369D)!important;color:#fff!important;border-color:var(--c-primary,#0F369D)!important;' : '') + 'min-height:72px;white-space:normal;display:flex;flex-direction:column;gap:6px;"><span>' + label(CATEGORIES[key]) + '</span><span>' + count + ' جهة</span></button>';
      }).join("") + '</div></div>';
      var active = rows.filter(function (r) { return r.contract_status === "active"; });
      var negotiating = rows.filter(function (r) { return r.contract_status === "negotiating"; });
      var revenue = rows.reduce(function (n, r) { return n + Number(r.documented_revenue || 0); }, 0);
      var html = "<div class=\"section\"><div style=\"display:flex;justify-content:space-between;gap:12px;align-items:center;flex-wrap:wrap;\"><div><h2 style=\"margin:0 0 4px;\"> <!--ssmpd-i18n:%D8%AC%D9%87%D8%A7%D8%AA%20%D8%A7%D9%84%D8%AA%D8%B9%D8%A7%D9%82%D8%AF-->جهات التعاقد</h2><p style=\"margin:0;color:var(--c-muted);font-size:13px;\">تتبّع الجهات، العقود، المرضى المرتبطين، والإيراد الموثق من فواتير الخدمات.</p></div><button class=\"btn\" id=\"ce-new\">إضافة جهة تعاقد</button></div>" +
        '<div class="kpis" style="margin-top:16px;"><div class="kpi-card"><div class="label">جهات نشطة</div><div class="value">' + active.length + '</div></div><div class="kpi-card"><div class="label">قيد التفاوض</div><div class="value">' + negotiating.length + "</div></div><div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D9%85%D8%B1%D8%B6%D9%89%20%D9%85%D8%B1%D8%AA%D8%A8%D8%B7%D9%88%D9%86-->مرضى مرتبطون</div><div class=\"value\">" + rows.reduce(function (n, r) { return n + Number(r.patients_count || 0); }, 0) + "</div></div><div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%A5%D9%8A%D8%B1%D8%A7%D8%AF%20%D9%85%D9%88%D8%AB%D9%82-->إيراد موثق</div><div class=\"value small\">" + (moneyHidden(rows, "documented_revenue") ? "—" : money(revenue)) + '</div></div></div></div>';
      if(window.SSMPDContractPrices&&window.SSMPDContractPrices.can())categoryTabs+='<div class="section"><button class="btn ghost" id="ce-center-prices">لائحة أسعار المركز — '+new Date().getFullYear()+'</button></div>';
      html = categoryTabs + html + '<div class="section"><h3 style="margin:0;">' + label(CATEGORIES[selectedCategory]) + '</h3></div>';
      var thead = "<div style=\"overflow:auto;\"><table><thead><tr><th>الجهة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th>نهاية العقد</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9%20%D8%A7%D9%84%D9%82%D8%A7%D8%AF%D9%85%D8%A9-->المتابعة القادمة</th><th>المرضى</th><th>الإيراد الموثق</th><th></th></tr></thead><tbody>";
      function rowHtml(r) { return '<tr><td><b>' + esc(r.entity_name) + '</b></td><td>' + (TYPES[r.entity_type] || r.entity_type) + '</td><td>' + statusPill(r.contract_status) + '</td><td>' + date(r.end_date) + '</td><td>' + date(r.next_follow_up_date) + '</td><td>' + Number(r.patients_count || 0) + '</td><td>' + money(r.documented_revenue) + '</td><td><button class="btn ghost sm" data-open="' + r.entity_id + '">فتح الملف</button>' + (canSuspend() && r.contract_status && r.contract_status !== "suspended" ? ' <button class="btn ghost sm" data-suspend-entity="' + r.entity_id + '">' + label("تعليق التعاقد") + '</button>' : "") + (canDelete() ? ' <button class="btn ghost sm" style="color:#b42318;" data-delete-entity="' + r.entity_id + '">' + label("حذف") + '</button>' : "") + '</td></tr>'; }
      var GROUPS = [["active", "تم التعاقد"], ["negotiating", "قيد التفاوض"], ["suspended", "معلّق"], ["expired", "منتهي"], ["rejected", "مرفوض"], ["", "بدون عقد"]];
      html += '<div class="section">';
      if (!rows.length) html += '<p style="text-align:center;color:var(--c-muted);padding:24px;">لا توجد جهات مسجلة في هذا التصنيف بعد. يمكنك إضافة أول جهة من زر «إضافة جهة تعاقد».</p>';
      else GROUPS.forEach(function (g) {
        var items = rows.filter(function (r) { return (r.contract_status || "") === g[0]; });
        var isOpen = !!openGroups[g[0] || "none"];
        html += '<div class="ce-group" style="margin-bottom:10px;"><button type="button" class="btn ce-group-btn" data-group="' + (g[0] || "none") + '" aria-expanded="' + isOpen + '" style="width:100%;justify-content:space-between;"><span>' + label(g[1]) + '</span><span class="cm-tab-badge" style="background:var(--c-primary);">' + items.length + '</span></button><div class="ce-group-body" ' + (isOpen ? "" : "hidden") + ' style="margin-top:8px;">' + (items.length ? thead + items.map(rowHtml).join("") + "</tbody></table></div>" : '<p style="color:var(--c-muted);padding:10px;">' + label("لا توجد جهات في هذه الحالة") + "</p>") + "</div></div>";
      });
      html += '<p style="font-size:11px;color:var(--c-muted);margin:12px 0 0;">الإيراد الموثق = مجموع فواتير الخدمات المسجلة للمريض بعد ربطه بالعقد. نسبة الخصم محفوظة في العقد ولا تتحول لقيمة نقدية إلا عند وجود فاتورة قبل الخصم.</p></div>';
      container.querySelector("#ce-view").innerHTML = html;
      if(window.SSMPDContractPrices&&window.SSMPDContractPrices.can()){var ph=document.createElement("div");ph.id="ce-price-host";container.querySelector("#ce-view").append(ph);window.SSMPDContractPrices.render(ph,selectedCategory);var cp=container.querySelector("#ce-center-prices");if(cp)cp.onclick=function(){selectedCategory="center";load(container);};}
      container.querySelectorAll("[data-ce-category]").forEach(function (b) { b.onclick = function () { selectedCategory = b.getAttribute("data-ce-category"); load(container); }; });
      container.querySelectorAll(".ce-group-btn").forEach(function (b) { b.onclick = function () {
        var key = b.getAttribute("data-group"), body = b.nextElementSibling, open = body.hasAttribute("hidden");
        if (open) body.removeAttribute("hidden"); else body.setAttribute("hidden", "");
        b.setAttribute("aria-expanded", String(open)); openGroups[key] = open;
      }; });
      container.querySelectorAll("[data-delete-entity]").forEach(function (b) { b.onclick = function () { var row = rows.find(function (r) { return r.entity_id === b.getAttribute("data-delete-entity"); }); if (row) openDelete({ id: row.entity_id, name: row.entity_name }, function () { load(container); }); }; });
      container.querySelectorAll("[data-suspend-entity]").forEach(function (b) { b.onclick = function () { b.disabled = true; suspendEntity(b.getAttribute("data-suspend-entity"), function () { load(container); }); setTimeout(function () { b.disabled = false; }, 1500); }; });
      document.getElementById("ce-new").onclick = function () { openCreate(container); };
      applyPermissions(container);
      container.querySelectorAll("[data-open]").forEach(function (b) { b.onclick = function () { openDetails(b.getAttribute("data-open"), container); }; });
    }).catch(function (e) { container.querySelector("#ce-view").innerHTML = '<div class="section"><p>تعذر تحميل جهات التعاقد: ' + esc(e.message) + '</p></div>'; });
  }

  function modal(title, html) {
    var bd = document.createElement("div"); bd.className = "modal-backdrop";
    bd.innerHTML = '<div class="modal" style="max-width:820px;"><div class="modal-head"><h3>' + title + '</h3><button class="modal-close">×</button></div>' + html + '</div>';
    bd._returnFocus=document.activeElement;document.body.appendChild(bd); bd.querySelector(".modal-close").onclick = function () { bd.remove(); }; bd.onclick = function (e) { if (e.target === bd) bd.remove(); }; return bd;
  }
  function input(id, label, type, value) { return '<div class="field"><label>' + label + '</label><input id="' + id + '" type="' + (type || "text") + '" value="' + esc(value || "") + '"></div>'; }

  // Owner 2026-11-25 («طبق الكل», mockup docs/ui-references/mockups/entities-look.html): no duplicate headings, required marks, inline errors, first group open.
  function ceFieldError(bd,id,msg){var f=bd.querySelector('#'+id),box=f&&f.closest('.field');if(!box)return;box.classList.add('ce-bad');var m=box.querySelector('.ce-err');if(!m){m=document.createElement('small');m.className='ce-err';box.appendChild(m);}m.textContent=msg;var d=box.closest('details');if(d)d.open=true;f.focus();f.addEventListener('input',function clear(){box.classList.remove('ce-bad');if(m.parentNode)m.remove();f.removeEventListener('input',clear);});}
  function ceTidyForm(bd,creating){[].forEach.call(bd.querySelectorAll('.modal .section > h4'),function(h){if(/بيانات المسؤول|العقد الأول|المتابعة/.test(h.textContent))h.remove();});if(creating){var n=bd.querySelector('#ce-name'),lb=n&&n.closest('.field')&&n.closest('.field').querySelector('label');if(lb&&!lb.querySelector('.ce-req'))lb.insertAdjacentHTML('beforeend',' <b class="ce-req" aria-hidden="true">*</b>');[].forEach.call(bd.querySelectorAll('.modal .field'),function(f){var c=f.querySelector('input,select,textarea'),l=f.querySelector('label');if(c&&l&&c.id!=='ce-name'&&!c.readOnly&&!l.querySelector('.ce-opt')&&c.tagName!=='SELECT')l.insertAdjacentHTML('beforeend',' <small class="ce-opt">(اختياري)</small>');});}var first=bd.querySelector('.modal details');if(first&&!creating)first.open=true;}
  function organizeContractForm(bd,creating){var groups=creating?[['بيانات المسؤول',['ce-contact','ce-title','ce-phone','ce-wa']],['العقد الأول',['ce-agreement','ce-start','ce-end','ce-status','ce-discount','ce-services']],['الكاش باك والتحويل',['ce-cashback','ce-cashback-recipient','ce-transfer']],['التوقيع والمستندات',['ce-signed-by','ce-signed-doc']],['المتابعة والملاحظات',['ce-notes','ce-follow']]]:[['مدة العقد وحالته',['cee-status','cee-agreement','cee-start','cee-end']],['الشروط والخصومات',['cee-discount','cee-services','cee-notes']],['الكاش باك والتحويل',['cee-cashback','cee-recipient','cee-transfer']],['التوقيع',['cee-signer']]];groups.forEach(function(g){var fields=g[1].map(id=>bd.querySelector('#'+id)?.closest('.field')).filter(Boolean);if(!fields.length)return;var fold=document.createElement('details');fold.className='wn-fold';var title=document.createElement('summary');title.textContent=g[0];fold.append(title);fields[0].before(fold);fields.forEach(n=>fold.append(n));});bd.addEventListener('invalid',function(ev){var fold=ev.target.closest('details');if(fold)fold.open=true;},true);}
  function openCreate(container) {
    var typeOpts = Object.keys(TYPES).map(function (k) { return '<option value="' + k + '">' + TYPES[k] + '</option>'; }).join("");
    var bd = modal("إضافة جهة تعاقد", '<div class="section" style="margin:0;"><h4>بيانات الجهة</h4>' + input("ce-name", "اسم الجهة", "text") + '<div class="field"><label for="ce-category">تصنيف جهة التعاقد</label><select id="ce-category">' + Object.keys(CATEGORIES).map(function (key) { return '<option value="' + key + '"' + (key === selectedCategory ? ' selected' : '') + '>' + label(CATEGORIES[key]) + '</option>'; }).join("") + '</select></div>' + '<div class="field"><label>نوع الجهة</label><select id="ce-type">' + typeOpts + '</select></div>' + input("ce-address", "العنوان", "text") +
      '<h4>بيانات المسؤول</h4>' + input("ce-contact", "اسم الشخص المسؤول", "text") + input("ce-title", "المسمى الوظيفي", "text") + input("ce-phone", "رقم التليفون", "tel") + input("ce-wa", "رقم واتساب", "tel") +
      '<h4>العقد الأول</h4>' + input("ce-agreement", "تاريخ توقيع العقد", "date", today()) + input("ce-start", "العقد بيبدأ من", "date", today()) + input("ce-end", "تاريخ انتهاء التعاقد", "date") +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AD%D8%A7%D9%84%D8%A9%20%D8%A7%D9%84%D8%AA%D8%B9%D8%A7%D9%82%D8%AF-->حالة التعاقد</label><select id=\"ce-status\">" + statusOptions("negotiating") + '</select></div>' + input("ce-discount", "نسبة الخصم المتفق عليها %", "number", "0") + input("ce-cashback", "نسبة الكاش باك %", "number", "0") + input("ce-cashback-recipient", "مستحق الكاش باك", "text") + input("ce-transfer", "رقم كاش باك / وسيلة التحويل", "text") +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A7%D8%AA%20%D8%A7%D9%84%D9%85%D8%AA%D9%81%D9%82%20%D8%B9%D9%84%D9%8A%D9%87%D8%A7-->الخدمات المتفق عليها</label><textarea id=\"ce-services\" rows=\"2\"></textarea></div><div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</label><textarea id=\"ce-notes\" rows=\"3\"></textarea></div>" +
      '<div class="field"><label>اسم مسؤول التعاقد</label><input value="' + esc((me && (me.name || me.email)) || "") + '" readonly></div>' + input("ce-signed-by", "اسم الموقّع على العقد", "text") + input("ce-signed-doc", "رابط خارجي اختياري للعقد", "url") + '<p style="font-size:12px;color:var(--c-muted);margin:-8px 0 14px;">بعد الحفظ يمكنك رفع ملف العقد نفسه وسيُحفظ تلقائيًا في Google Drive.</p>' +
      "<h4> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9-->المتابعة</h4><div class=\"field\"><label>موعد المتابعة القادمة</label><input id=\"ce-follow\" type=\"date\"></div><button class=\"btn block\" id=\"ce-save\">حفظ جهة التعاقد</button></div>");
    organizeContractForm(bd,true);ceTidyForm(bd,true);
    function contextualTypes(){var category=bd.querySelector('#ce-category').value,type=bd.querySelector('#ce-type'),previous=type.value,keys=category==='cash'?Object.keys(TYPES):category==='doctor_referrals'?['center','clinic','other']:['other'];type.innerHTML=keys.map(function(k){return '<option value="'+k+'">'+(k==='other'?'جهة أخرى':TYPES[k])+'</option>';}).join('');if(keys.indexOf(previous)>=0)type.value=previous;}
    bd.querySelector('#ce-category').onchange=contextualTypes;contextualTypes();
    bd.querySelector("#ce-save").onclick = function () {
      var name = bd.querySelector("#ce-name").value.trim(); if (!name) { ceFieldError(bd, "ce-name", "اكتب اسم الجهة"); T.show("اكتب اسم الجهة", "error"); return; }
      var pct = function (id) { var n = Number(bd.querySelector(id).value || 0); return isFinite(n) ? n : 0; };
      var entity = { category: bd.querySelector("#ce-category").value, name: name, entity_type: bd.querySelector("#ce-type").value, address: bd.querySelector("#ce-address").value.trim() || null, owner_admin_id: me.id, created_by: me.id, notes: bd.querySelector("#ce-notes").value.trim() || null };
      var contact = { full_name: bd.querySelector("#ce-contact").value.trim(), job_title: bd.querySelector("#ce-title").value.trim() || null, phone: bd.querySelector("#ce-phone").value.trim() || null, whatsapp: bd.querySelector("#ce-wa").value.trim() || null };
      var contract = { agreement_date: bd.querySelector("#ce-agreement").value || null, start_date: bd.querySelector("#ce-start").value || today(), end_date: bd.querySelector("#ce-end").value || null, status: bd.querySelector("#ce-status").value, discount_percent: pct("#ce-discount"), cashback_percent: pct("#ce-cashback"), cashback_recipient: bd.querySelector("#ce-cashback-recipient").value.trim() || null, cashback_transfer_method: bd.querySelector("#ce-transfer").value.trim() || null, services: bd.querySelector("#ce-services").value.trim() || null, signed_by_name: bd.querySelector("#ce-signed-by").value.trim() || null, signed_document_url: bd.querySelector("#ce-signed-doc").value.trim() || null, created_by: me.id };
      var follow = bd.querySelector("#ce-follow").value; var activity = follow ? { activity_type: "note", summary: "تم إنشاء ملف جهة التعاقد", next_follow_up_date: follow, created_by: me.id } : null;
      bd.querySelector("#ce-save").disabled = true;
      window.SSMPDDb.createContractingEntity(entity, contact, contract, activity).then(function (created) { selectedCategory = entity.category; T.show("تم حفظ جهة التعاقد"); bd.remove(); load(container); openDetails(created.id, container); }).catch(function (e) { bd.querySelector("#ce-save").disabled = false; T.show("خطأ: " + e.message, "error"); });
    };
  }

  function openDetails(entityId, container) {
    var bd = modal("ملف جهة التعاقد", '<div class="loading">بيحمّل الملف…</div>');
    if(window.SSMPDContractNavigation&&container.querySelector('#ce-view')){var returnFocus=bd._returnFocus;bd.classList.add('wn-inline-file');bd.onclick=null;container.append(bd);container._ceFile=bd;container.querySelector('#ce-view').hidden=true;bd._ceFinish=function(){bd.remove();container._ceFile=null;var view=container.querySelector('#ce-view');if(view)view.hidden=false;if(container._ceRefresh)container._ceRefresh().catch(function(){});if(returnFocus&&returnFocus.isConnected)returnFocus.focus();};bd.addEventListener('click',function(ev){if(ev.target.closest('.modal-close')){ev.preventDefault();ev.stopImmediatePropagation();bd._ceFinish();}},true);}
    function reload() {
      window.SSMPDDb.getContractingEntityDetails(entityId).then(function (d) {
        var activeContract = d.contracts.filter(function (c) { return c.status === "active"; })[0] || d.contracts[0];
        var total = d.finance.reduce(function (n, r) { return n + Number(r.documented_revenue || 0); }, 0);
        var cash = d.finance.reduce(function (n, r) { return n + Number(r.cashback_due || 0); }, 0);
        var html = '<div class="section" style="margin:0 0 12px;"><div style="display:flex;justify-content:space-between;gap:8px;align-items:start;"><div><h2 style="margin:0 0 5px;">' + esc(d.entity.name) + '</h2><p>' + label(CATEGORIES[d.entity.category || 'cash']) + '</p><div>' + (TYPES[d.entity.entity_type] || d.entity.entity_type) + ' · ' + statusPill(activeContract && activeContract.status) + '</div><p style="color:var(--c-muted);font-size:12px;">' + esc(d.entity.address || "لا يوجد عنوان") + "</p></div><button class=\"btn sm\" id=\"ced-link\">ربط مريض</button></div><div class=\"kpis\" style=\"margin-top:12px;\"><div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D9%85%D8%B1%D8%B6%D9%89%20%D9%85%D8%B1%D8%AA%D8%A8%D8%B7%D9%88%D9%86-->مرضى مرتبطون</div><div class=\"value\">" + d.finance.length + "</div></div><div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%A5%D9%8A%D8%B1%D8%A7%D8%AF%20%D9%85%D9%88%D8%AB%D9%82-->إيراد موثق</div><div class=\"value small\">" + (moneyHidden(d.finance, "documented_revenue") ? "—" : money(total)) + '</div></div><div class="kpi-card"><div class="label">كاش باك مستحق</div><div class="value small">' + (moneyHidden(d.finance, "cashback_due") ? "—" : money(cash)) + '</div></div></div></div>';
        html += '<div class="section"><h4>بيانات التواصل</h4>' + (d.contacts.length ? d.contacts.map(function (c) { return '<div style="padding:7px 0;border-bottom:1px solid var(--c-border);"><b>' + esc(c.full_name) + '</b> — ' + esc(c.job_title || "") + '<br><span style="font-size:12px;color:var(--c-muted);">' + esc(c.phone || "") + (c.whatsapp ? " · واتساب: " + esc(c.whatsapp) : "") + '</span></div>'; }).join("") : '<p>لا توجد بيانات اتصال.</p>') + '</div>';
        html += "<div class=\"section\"><h4>العقود</h4><div style=\"overflow:auto\"><table><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D9%85%D9%86-->من</th><th> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89-->إلى</th><th>خصم</th><th>كاش باك</th><th>الخدمات</th><th>العقد الموقع</th></tr></thead><tbody>" + d.contracts.map(function (c) { var file = c.signed_document_url ? '<a class="btn ghost sm" href="' + esc(c.signed_document_url) + '" target="_blank" rel="noopener">فتح العقد</a>' : ''; return '<tr><td>' + statusPill(c.status) + '<button class="btn ghost sm" style="display:block;margin-top:8px;white-space:nowrap;" data-edit-contract="' + c.id + '">تعديل العقد</button>' + (window.SSMPDContractPriceRules ? '<button class="btn ghost sm" style="display:block;margin-top:8px;white-space:nowrap;" data-price-rules="' + c.id + '">قواعد التسعير</button>' : '') + (c.status !== "active" && c.status !== "expired" && c.status !== "rejected" && canActivate() ? '<button class="btn sm" style="display:block;margin-top:8px;white-space:nowrap;" data-activate-contract="' + c.id + '">تفعيل العقد</button>' : '') + '</td><td>' + date(c.start_date) + '</td><td>' + date(c.end_date) + '</td><td>' + c.discount_percent + '%</td><td>' + c.cashback_percent + '%</td><td>' + esc(c.services || "—") + '</td><td style="white-space:nowrap;">' + file + '<button class="btn ghost sm" data-upload-contract="' + c.id + '">رفع' + (file ? '/استبدال' : ' العقد') + '</button></td></tr>'; }).join("") + '</tbody></table></div></div>';
        html += "<div class=\"section\"><h4>المرضى والإيراد الموثق</h4><div style=\"overflow:auto\"><table><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%83%D9%88%D8%AF-->الكود</th><th> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF%20%D8%A7%D9%84%D9%81%D9%88%D8%A7%D8%AA%D9%8A%D8%B1-->عدد الفواتير</th><th>الإيراد</th><th>الكاش باك</th><th>بعد الكاش باك</th></tr></thead><tbody>" + (d.finance.length ? d.finance.map(function (r) { return '<tr><td>' + esc(r.patient_name) + '</td><td>' + esc(r.patient_code) + '</td><td>' + r.invoices_count + '</td><td>' + money(r.documented_revenue) + '</td><td>' + money(r.cashback_due) + '</td><td>' + money(r.net_after_cashback) + '</td></tr>'; }).join("") : '<tr><td colspan="6">لا يوجد مرضى مرتبطون بعد.</td></tr>') + '</tbody></table></div></div>';
        html += "<div class=\"section\"><h4> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9-->المتابعة</h4><div class=\"field\"><label>تسجيل متابعة</label><textarea id=\"ced-note\" rows=\"2\" placeholder=\"نتيجة الاتصال أو الاجتماع\"></textarea></div><div style=\"display:flex;gap:8px;align-items:end;flex-wrap:wrap;\"><div class=\"field\" style=\"margin:0;min-width:160px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</label><select id=\"ced-type\">" + Object.keys(ACTIVITY).map(function (k) { return '<option value="' + k + '">' + ACTIVITY[k] + '</option>'; }).join("") + "</select></div><div class=\"field\" style=\"margin:0;min-width:160px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9%20%D8%A7%D9%84%D9%82%D8%A7%D8%AF%D9%85%D8%A9-->المتابعة القادمة</label><input id=\"ced-follow\" type=\"date\"></div><button class=\"btn sm\" id=\"ced-add\">حفظ المتابعة</button></div><div style=\"margin-top:14px;\">" + (d.activities.length ? d.activities.map(function (a) { return '<div style="padding:8px 0;border-bottom:1px solid var(--c-border);"><b>' + (ACTIVITY[a.activity_type] || a.activity_type) + '</b> — ' + esc(a.summary) + '<br><span style="font-size:11px;color:var(--c-muted);">المتابعة: ' + date(a.next_follow_up_date) + ' · ' + date(a.created_at) + '</span></div>'; }).join("") : '<p>لا توجد متابعات.</p>') + '</div></div>';
        bd.querySelector(".modal").innerHTML = '<div class="modal-head"><h3>ملف جهة التعاقد</h3><button class="modal-close">×</button></div>' + html;
        if(window.SSMPDContractMarketing&&window.SSMPDRoles.canModuleAction(window.SSMPDAuth.currentAdmin,'contracting_entities','update')){var marketing=document.createElement('button');marketing.type='button';marketing.className='btn ghost';marketing.textContent='اللوجو والنشر التلقائي';marketing.onclick=function(){window.SSMPDContractMarketing.open('entity',entityId);};bd.querySelector('.modal-head').after(marketing);}
        bd.querySelector(".modal-close").onclick = function () { bd.remove(); };
        bd.querySelector("#ced-add").onclick = function () { var summary = bd.querySelector("#ced-note").value.trim(); if (!summary) return T.show("اكتب ملخص المتابعة", "error"); window.SSMPDDb.addContractActivity({ entity_id: entityId, contract_id: activeContract && activeContract.id, activity_type: bd.querySelector("#ced-type").value, summary: summary, next_follow_up_date: bd.querySelector("#ced-follow").value || null, created_by: me.id }).then(function () { reload(); load(container); }).catch(function (e) { T.show(e.message, "error"); }); };
        bd.querySelector("#ced-link").onclick = function () { if (!activeContract) return T.show("سجل عقدًا للجهة أولًا", "error"); openLinkPatient(activeContract, reload, container); };
        bd.querySelectorAll("[data-edit-contract]").forEach(function (b) { b.onclick = function () {
          var contract = d.contracts.find(function (c) { return c.id === b.getAttribute("data-edit-contract"); });
          if (contract) openEditContract(contract, function () { reload(); load(container); });
        }; });
        bd.querySelectorAll("[data-price-rules]").forEach(function (b) { b.onclick = function () { window.SSMPDContractPriceRules.open(b.getAttribute("data-price-rules")); }; });
        bd.querySelectorAll("[data-upload-contract]").forEach(function (b) { b.onclick = function () { openContractUpload(b.getAttribute("data-upload-contract"), reload); }; });
        bd.querySelectorAll("[data-activate-contract]").forEach(function (b) { b.onclick = function () { activateContract(b.getAttribute("data-activate-contract"), b, function () { reload(); load(container); }); }; });
        applyPermissions(bd);
        if(window.SSMPDContractNavigation)window.SSMPDContractNavigation.file(bd,d,{canSuspend:canSuspend(),canDelete:canDelete(),suspend:function(){suspendEntity(entityId,function(){reload();load(container);});},remove:function(){openDelete(d.entity,function(){if(bd._ceFinish)bd._ceFinish();else{bd.remove();load(container);}});}});
      }).catch(function (e) { bd.querySelector(".modal").innerHTML = '<div class="modal-head"><h3>خطأ</h3><button class="modal-close">×</button></div><p>' + esc(e.message) + '</p>'; bd.querySelector(".modal-close").onclick = function () { bd.remove(); }; });
    }
    reload();
  }

  function openEditContract(contract, done) {
    var options = statusOptions(contract.status);
    var bd = modal("تعديل العقد", '<form id="cee-form" class="section" style="margin:0;">' +
      "<div class=\"field\"><label for=\"cee-status\"> <!--ssmpd-i18n:%D8%AD%D8%A7%D9%84%D8%A9%20%D8%A7%D9%84%D8%AA%D8%B9%D8%A7%D9%82%D8%AF-->حالة التعاقد</label><select id=\"cee-status\">" + options + '</select></div>' +
      input("cee-agreement", "تاريخ التعاقد", "date", contract.agreement_date) +
      input("cee-start", "تاريخ بداية التعاقد", "date", contract.start_date) +
      input("cee-end", "تاريخ انتهاء التعاقد", "date", contract.end_date) +
      input("cee-discount", "نسبة الخصم المتفق عليها %", "number", String(contract.discount_percent || 0)) +
      input("cee-cashback", "نسبة الكاش باك %", "number", String(contract.cashback_percent || 0)) +
      input("cee-recipient", "مستحق الكاش باك", "text", contract.cashback_recipient) +
      input("cee-transfer", "رقم كاش باك / وسيلة التحويل", "text", contract.cashback_transfer_method) +
      "<div class=\"field\"><label for=\"cee-services\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A7%D8%AA%20%D8%A7%D9%84%D9%85%D8%AA%D9%81%D9%82%20%D8%B9%D9%84%D9%8A%D9%87%D8%A7-->الخدمات المتفق عليها</label><textarea id=\"cee-services\" rows=\"2\">" + esc(contract.services) + '</textarea></div>' +
      '<div class="field"><label for="cee-notes">ملاحظات العقد</label><textarea id="cee-notes" rows="3">' + esc(contract.terms_notes) + '</textarea></div>' +
      '<fieldset><legend>تطبيق العقد في حجز الخدمات</legend><div class="field"><label>نوع المعاملة</label><select id="cee-booking-kind">'+[['discount','خصم مباشر للمريض'],['insurer','تغطية على الجهة'],['referral','إحالة']].map(function(x){return '<option value="'+x[0]+'" '+(x[0]===(contract.booking_billing_kind||'discount')?'selected':'')+'>'+x[1]+'</option>';}).join('')+'</select></div>'+input('cee-booking-coverage','نسبة تغطية الجهة %','number',contract.booking_coverage||0)+'<div data-contract-services>جاري تحميل الخدمات…</div><p>الخدمات المختارة تستخدم نسبة الخصم أعلاه. التغطية تخص الخدمة دون إضافات المستلزمات.</p></fieldset>' +
      input("cee-signer", "اسم الموقّع على العقد", "text", contract.signed_by_name) +
      "<div style=\"display:flex;gap:8px;flex-wrap:wrap;\"><button type=\"submit\" class=\"btn\" id=\"cee-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8%20%D8%A7%D9%84%D8%AA%D8%B9%D8%AF%D9%8A%D9%84%D8%A7%D8%AA-->حفظ التعديلات</button><button type=\"button\" class=\"btn ghost\" id=\"cee-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div></form>");
    organizeContractForm(bd,false);ceTidyForm(bd,false);var serviceField=bd.querySelector('[data-contract-services]').closest('fieldset');if(serviceField){var serviceFold=document.createElement('details');serviceFold.className='wn-fold';serviceFold.innerHTML='<summary>تطبيق العقد والخدمات المشمولة</summary>';serviceField.before(serviceFold);serviceFold.append(serviceField);}
    if(window.SSMPDDb.listPricingServices){bd.querySelector('#cee-save').disabled=true;window.SSMPDDb.listPricingServices().then(function(rows){if(!bd.isConnected)return;bd.querySelector('#cee-save').disabled=false;bd.querySelector('[data-contract-services]').innerHTML=(rows.data||rows||[]).filter(function(x){return x.active&&x.booking_enabled;}).map(function(x){return '<label style="display:block"><input type="checkbox" data-contract-service value="'+esc(x.id)+'" '+((contract.booking_service_ids||[]).includes(x.id)?'checked':'')+'> '+esc(x.name)+'</label>';}).join('')||'<p>فعّل خدمات الحجز من التسعير أولًا.</p>';var servicesBox=bd.querySelector('[data-contract-services]'),search=document.createElement('input'),count=document.createElement('p');search.type='search';search.placeholder='ابحث عن خدمة أو كلمة';search.setAttribute('aria-label','بحث الخدمات المشمولة');servicesBox.before(search,count);function filterServices(){var term=search.value.trim().toLocaleLowerCase(),labels=servicesBox.querySelectorAll('label');labels.forEach(n=>n.hidden=!!term&&!n.textContent.toLocaleLowerCase().includes(term));count.textContent='الخدمات المختارة '+servicesBox.querySelectorAll('input:checked').length+' من '+labels.length;}search.oninput=filterServices;servicesBox.addEventListener('change',filterServices);filterServices();}).catch(function(err){if(bd.isConnected){bd.querySelector('[data-contract-services]').textContent=err.message;bd.querySelector('#cee-save').disabled=true;}});}
    bd.querySelectorAll(".field").forEach(function (field) {
      var control = field.querySelector("input");
      if (control) field.querySelector("label").htmlFor = control.id;
    });
    bd.querySelector("#cee-start").required = true;
    ["#cee-discount", "#cee-cashback"].forEach(function (id) {
      var control = bd.querySelector(id); control.min = "0"; control.max = "100"; control.step = "0.01";
    });
    bd.querySelector("#cee-cancel").onclick = function () { bd.remove(); };
    bd.querySelector("#cee-form").onsubmit = function (event) {
      event.preventDefault();
      var button = bd.querySelector("#cee-save");
      if (button.disabled) return;
      var value = function (id) { return bd.querySelector("#cee-" + id).value.trim(); };
      var start = value("start"), end = value("end");
      if (!start) return T.show("حدد تاريخ بداية التعاقد", "error");
      if (end && end < start) return T.show("تاريخ انتهاء التعاقد لازم يكون في نفس يوم البداية أو بعده", "error");
      var discount = Number(value("discount")), cashback = Number(value("cashback"));
      if (!isFinite(discount) || !isFinite(cashback) || discount < 0 || discount > 100 || cashback < 0 || cashback > 100) return T.show("نسبة الخصم والكاش باك لازم تكون بين 0 و100", "error");
      var patch = {
        booking_service_ids:Array.from(bd.querySelectorAll('[data-contract-service]:checked')).map(function(x){return x.value;}),
        booking_billing_kind:value('booking-kind'),booking_coverage:Number(value('booking-coverage')),
        status: value("status"), agreement_date: value("agreement") || null,
        start_date: start, end_date: end || null,
        discount_percent: discount, cashback_percent: cashback,
        cashback_recipient: value("recipient") || null, cashback_transfer_method: value("transfer") || null,
        services: value("services") || null, terms_notes: value("notes") || null, signed_by_name: value("signer") || null
      };
      button.disabled = true; button.textContent = "جارٍ الحفظ…";
      window.SSMPDDb.updateContractingEntityContract(contract.id, contract.entity_id, patch).then(function () {
        T.show("تم تعديل العقد"); bd.remove(); done();
      }).catch(function (e) {
        button.disabled = false; button.textContent = "حفظ التعديلات";
        T.show("تعذر حفظ التعديلات: " + e.message, "error");
      });
    };
    bd.querySelector("#cee-status").focus();
  }

  function openContractUpload(contractId, done) {
    var bd = modal("رفع العقد الموقع", '<p style="font-size:12px;color:var(--c-muted);">PDF أو Word أو صورة. سيُحفظ في Google Drive داخل ملف جهة التعاقد.</p><div class="field"><label>ملف العقد</label><input id="ceu-file" type="file" accept=".pdf,.doc,.docx,.png,.jpg,.jpeg"></div><button class="btn block" id="ceu-save">رفع العقد</button>');
    bd.querySelector("#ceu-save").onclick = function () {
      var file = bd.querySelector("#ceu-file").files[0];
      if (!file) return T.show("اختر ملف العقد", "error");
      if (file.size > 15 * 1024 * 1024) return T.show("أقصى حجم للعقد 15 ميجابايت", "error");
      var fd = new FormData(); fd.append("contract_id", contractId); fd.append("file", file);
      var button = bd.querySelector("#ceu-save"); button.disabled = true; button.textContent = "جارٍ الرفع…";
      window.SSMPDDb.uploadContractingEntityContract(fd).then(function () { T.show("تم حفظ العقد على Google Drive"); bd.remove(); done(); }).catch(function (e) { button.disabled = false; button.textContent = "رفع العقد"; T.show("خطأ: " + e.message, "error"); });
    };
  }

  function openLinkPatient(contract, done, container) {
    var bd = modal("ربط مريض بعقد", "<p style=\"font-size:12px;color:var(--c-muted);\">ابحث بالاسم أو رقم الهاتف أو كود المريض. الربط لا يعرض الملف الطبي هنا.</p><div class=\"field\"><label> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</label><input id=\"cl-search\" placeholder=\"اكتب 3 حروف على الأقل\"></div><div id=\"cl-results\"></div>");
    bd.querySelector("#cl-search").oninput = function () { var q = this.value.trim(); var box = bd.querySelector("#cl-results"); if (q.length < 3) { box.innerHTML = ""; return; } window.SSMPDDb.searchPatientsBasic(q).then(function (rows) { box.innerHTML = (rows || []).map(function (p) { return '<button class="btn ghost sm" style="margin:3px;" data-p="' + p.id + '">' + esc(p.full_name) + ' — ' + esc(p.patient_code || "") + '</button>'; }).join("") || '<p>لا توجد نتائج.</p>'; box.querySelectorAll("[data-p]").forEach(function (b) { b.onclick = function () { window.SSMPDDb.linkPatientToContract({ contract_id: contract.id, patient_id: b.getAttribute("data-p"), linked_from: today(), linked_by: me.id }).then(function () { T.show("تم ربط المريض بالعقد"); bd.remove(); done(); load(container); }).catch(function (e) { T.show(e.message.indexOf("current") !== -1 ? "المريض مرتبط حاليًا بعقد آخر" : e.message, "error"); }); }; }); }); };
  }

  window.SSMPDRenderContractingEntities = { render: render };
})();



