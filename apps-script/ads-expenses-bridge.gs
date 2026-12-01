/* Read-only bridge. Update the EXISTING ads-expenses Web App deployment.
   Do not replace the Drive archive Code.gs or change dashboard config.js.
   Bank reconciliation is deliberately never read or added to totals. */
var ADS_EXPENSES_SHEET_ID = '1iWLoprZNt-F2GTEhpTs6JiOYV5mq7YfIbN7ugAfx_ik';

// Requires ?token= matching Script property ADS_BRIDGE_TOKEN. If the property is not set the check is skipped
// (backward compatible) - set it BEFORE relying on this. Called only by the ads-expenses-proxy edge function.
function tokenOk_(e) {
  var expected = PropertiesService.getScriptProperties().getProperty('ADS_BRIDGE_TOKEN');
  if (!expected) return true;
  var given = (e && e.parameter && e.parameter.token) || '';
  if (given.length !== expected.length) return false;
  var diff = 0;
  for (var i = 0; i < expected.length; i++) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

function doGet(e) {
  var out;
  if (!tokenOk_(e)) return ContentService.createTextOutput(JSON.stringify({ error: 'unauthorized' })).setMimeType(ContentService.MimeType.JSON);
  try { out = readAdsExpenses_(SpreadsheetApp.openById(ADS_EXPENSES_SHEET_ID)); }
  catch (error) { out = { error: 'تعذر قراءة المصدر المالي: ' + error.message }; }
  return ContentService.createTextOutput(JSON.stringify(out)).setMimeType(ContentService.MimeType.JSON);
}

function readAdsExpenses_(ss) {
  var tz = ss.getSpreadsheetTimeZone();
  var currentMonth = Utilities.formatDate(new Date(), 'Africa/Cairo', 'yyyy-MM');
  function text(value) { return value == null ? '' : String(value).trim(); }
  function date(value) {
    if (value instanceof Date && !isNaN(value.getTime())) return Utilities.formatDate(value, tz, 'yyyy-MM-dd');
    if (typeof value === 'number' && isFinite(value) && value > 0) return new Date(Math.floor(value - 25569) * 86400000).toISOString().slice(0, 10);
    var s = text(value), m;
    if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
    if ((m = s.match(/^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/))) return m[3] + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[1]).slice(-2);
    return '';
  }
  function month(value, day) {
    if (value instanceof Date) return Utilities.formatDate(value, tz, 'yyyy-MM');
    var s = text(value);
    if (/^\d{4}-(0[1-9]|1[0-2])$/.test(s)) return s;
    if (s && s !== '-') throw new Error('شهر غير صالح: ' + s);
    return day ? day.slice(0, 7) : '';
  }
  function money(value, location) {
    if (value === '' || value == null) throw new Error('قيمة مالية فارغة في ' + location);
    var s = text(value).replace(/[٠-٩]/g, function(c) { return String(c.charCodeAt(0)-1632); }).replace(/[,٬\s]/g, '').replace(/٫/g, '.').replace(/−/g, '-');
    var n = typeof value === 'number' ? value : /^[-+]?\d+(\.\d+)?$/.test(s) ? Number(s) : NaN;
    if (!isFinite(n)) throw new Error('قيمة مالية أو معادلة غير صالحة في ' + location);
    return Math.round(n * 100) / 100;
  }
  function table(name, required) {
    var sheet = ss.getSheetByName(name);
    if (!sheet) throw new Error('الشيت غير موجود: ' + name);
    var rows = sheet.getDataRange().getValues(), headers = (rows[0] || []).map(text), columns = {};
    required.forEach(function(h) { var index = headers.indexOf(h); if (index < 0) throw new Error('عمود غير موجود في ' + name + ': ' + h); columns[h] = index; });
    return { name: name, rows: rows.slice(1), headers: headers, columns: columns };
  }
  function cell(t, row, h) { var index = t.headers.indexOf(h); return index < 0 ? '' : row[index]; }
  function detailRows(t, vendorHeader) {
    var result = [];
    t.rows.forEach(function(row, i) {
      var day = date(cell(t,row,'التاريخ')), value = cell(t,row,'القيمة (جم)');
      if (!day && (value === '' || value == null)) return;
      if (!day && text(cell(t,row,'التاريخ'))) throw new Error('تاريخ غير صالح في ' + t.name + ' صف ' + (i+2));
      var m = month(cell(t,row,'الشهر'),day);
      if (!m) throw new Error('الحركة بلا تاريخ أو شهر في ' + t.name + ' صف ' + (i+2));
      if (day && m !== day.slice(0,7)) throw new Error('الشهر لا يطابق التاريخ في ' + t.name + ' صف ' + (i+2));
      var amount = money(value,t.name+' صف '+(i+2)), type = vendorHeader ? '' : text(cell(t,row,'النوع'));
      if (!vendorHeader && type !== 'سحب' && type !== 'سداد') throw new Error('نوع حركة غير معروف في صف '+(i+2));
      if ((vendorHeader || type === 'سحب') && amount > 0 || type === 'سداد' && amount < 0) throw new Error('إشارة القيمة لا تطابق نوع الحركة في '+t.name+' صف '+(i+2));
      var code=text(cell(t,row,'كود العملية')), card=text(cell(t,row,'آخر 4 أرقام')), vendor=vendorHeader?text(cell(t,row,vendorHeader)):'Facebook';
      var timeValue=cell(t,row,'الوقت'), time=timeValue instanceof Date?Utilities.formatDate(timeValue,tz,'HH:mm'):text(timeValue);
      var item={date:day,time:time,amount:amount,opCode:code,description:text(cell(t,row,'البيان')),month:m,notes:text(cell(t,row,'ملاحظات')),source:text(cell(t,row,'المصدر')),verificationStatus:text(cell(t,row,'حالة التحقق')),cardLast4:card,sourceFile:text(cell(t,row,'ملف المصدر')),sourceRow:i+2};
      if(vendorHeader){item.vendor=vendor;item.originalCurrency=text(cell(t,row,'العملة الأصلية'));item.originalAmount=cell(t,row,'القيمة الأصلية');item.exchangeRate=cell(t,row,'سعر الصرف (AED->EGP)');}else item.type=type;
      // Calculate a matching key independently of the broken ARRAYFORMULA.
      // Keep all source rows. A matching key is not permission to delete a transaction.
      item.dedupeKey=[day||m,amount.toFixed(2),code&&code!=='-'?code.toUpperCase():vendor,type,card].join('|');
      result.push(item);
    });
    return result;
  }
  var tx=table('سجل الحركات',['التاريخ','النوع','القيمة (جم)','الشهر']);
  var oe=table('اشتراكات ومصروفات أخرى',['التاريخ','الجهة/الاشتراك','القيمة (جم)','الشهر']);
  var close=table('الإقفال الشهري',['الشهر','إجمالي سحوبات فيسبوك','إجمالي المسدد','إجمالي اشتراكات ومصروفات أخرى','صافي الحركة','الرصيد المرحّل (افتتاحي)','الرصيد الختامي']);
  var transactions=detailRows(tx,null), otherExpensesItems=detailRows(oe,'الجهة/الاشتراك'), monthly=[];
  close.rows.forEach(function(row,i){
    var value=cell(close,row,'الشهر');
    if(!(value instanceof Date)&&!/^\d{4}-(0[1-9]|1[0-2])$/.test(text(value)))return;
    var m=month(value);if(m>currentMonth)return;
    function n(h){return money(cell(close,row,h),close.name+' صف '+(i+2)+' '+h);}
    monthly.push({month:m,fbSpend:n('إجمالي سحوبات فيسبوك'),paid:n('إجمالي المسدد'),otherExpenses:n('إجمالي اشتراكات ومصروفات أخرى'),netMovement:n('صافي الحركة'),openingBalance:n('الرصيد المرحّل (افتتاحي)'),closingBalance:n('الرصيد الختامي')});
  });
  monthly.sort(function(a,b){return a.month.localeCompare(b.month);});
  var issues=[],seen={};
  transactions.concat(otherExpensesItems).forEach(function(t){if(seen[t.dedupeKey])issues.push('حركتان لهما مفتاح مطابقة واحد: '+t.date);seen[t.dedupeKey]=true;});
  function sum(items,m,type){return items.filter(function(t){return t.month===m&&(!type||t.type===type);}).reduce(function(total,t){return total+Math.round(t.amount*100);},0);}
  monthly.forEach(function(m,i){
    var matches=sum(transactions,m.month,'سحب')===Math.round(m.fbSpend*100)&&sum(transactions,m.month,'سداد')===Math.round(m.paid*100)&&sum(otherExpensesItems,m.month)===Math.round(m.otherExpenses*100);
    var net=Math.round(m.fbSpend*100)+Math.round(m.paid*100)+Math.round(m.otherExpenses*100);
    if(!matches||net!==Math.round(m.netMovement*100)||Math.round(m.openingBalance*100)+net!==Math.round(m.closingBalance*100))issues.push('اختلاف بين الإقفال والحركات في '+m.month);
    if(i&&Math.round(m.openingBalance*100)!==Math.round(monthly[i-1].closingBalance*100))issues.push('الرصيد الافتتاحي لا يطابق الشهر السابق في '+m.month);
  });
  var days=transactions.concat(otherExpensesItems).map(function(t){return t.date;}).filter(Boolean).sort();
  // «مصروفات ومطالبات» (help 424): the platform claims and their case-by-case lines, read as plain rows. A missing tab is not an
  // error (the e-mail chat adds «تفاصيل المطالبات» later) - it is simply not in claimTabsOk, so the server keeps what it has.
  var claims=plainRows_(ss,CLAIMS_SHEET,tz), claimLines=plainRows_(ss,CLAIM_LINES_SHEET,tz);
  return {sourceSpreadsheetId:ADS_EXPENSES_SHEET_ID,sourceTitle:ss.getName(),generatedAt:new Date().toISOString(),lastRecordAt:days.length?days[days.length-1]:null,monthly:monthly,transactions:transactions,otherExpensesItems:otherExpensesItems,dataQualityIssues:issues,
    claims:claims.rows,claimLines:claimLines.rows,claimTabsOk:[claims.ok?'claims':'',claimLines.ok?'claim_lines':''].filter(String)};
}

// ---------------- «مصروفات ومطالبات» (help 424) ----------------
// Reading: the two claim tabs as plain rows (header -> value; dates as yyyy-MM-dd). Writing (doPost, the ec-sync edge function only):
// exactly two operations, both idempotent - append ONE «سداد» line to «سجل الحركات» (skipped when its code is already there) and
// update the payment columns of ONE claim row in «مطالبات المنصات». Nothing is ever deleted or rewritten anywhere else.
// Writes REQUIRE the Script property ADS_BRIDGE_TOKEN (no token property = writes refused).
var CLAIMS_SHEET = 'مطالبات المنصات', CLAIM_LINES_SHEET = 'تفاصيل المطالبات', TX_SHEET = 'سجل الحركات';

function plainRows_(ss, name, tz) {
  var sheet = ss.getSheetByName(name);
  if (!sheet) return { ok: false, rows: [] };
  var values = sheet.getDataRange().getValues() || [];
  if (!values.length) return { ok: false, rows: [] };   // an empty tab (not even a header) is not read: the server keeps what it has
  var headers = (values[0] || []).map(function(h) { return h == null ? '' : String(h).trim(); }), rows = [];
  for (var i = 1; i < values.length; i++) {
    var row = values[i], o = {}, any = false;
    headers.forEach(function(h, j) {
      if (!h) return;
      var v = row[j];
      if (v instanceof Date && !isNaN(v.getTime())) v = Utilities.formatDate(v, tz, h.indexOf('الشهر') >= 0 ? 'yyyy-MM' : 'yyyy-MM-dd');
      else v = v == null ? '' : String(v).trim();
      if (v !== '') any = true;
      o[h] = v;
    });
    if (any) { o._row = i + 1; rows.push(o); }
  }
  return { ok: true, rows: rows };
}

function writeTokenOk_(given) {
  var expected = PropertiesService.getScriptProperties().getProperty('ADS_BRIDGE_TOKEN');
  if (!expected || !given || given.length !== expected.length) return false;
  var diff = 0;
  for (var i = 0; i < expected.length; i++) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

function doPost(e) {
  var out;
  try {
    var body = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    if (!writeTokenOk_(body.token || (e && e.parameter && e.parameter.token) || '')) return json_({ ok: false, error: 'unauthorized' });
    var lock = LockService.getScriptLock();
    lock.waitLock(20000);
    try {
      var ss = SpreadsheetApp.openById(ADS_EXPENSES_SHEET_ID);
      if (body.op === 'payment_row') out = writePaymentRow_(ss, body.payload || {});
      else if (body.op === 'claim_paid') out = writeClaimPaid_(ss, body.payload || {});
      else out = { ok: false, error: 'unknown op' };
    } finally { lock.releaseLock(); }
  } catch (error) { out = { ok: false, error: String(error && error.message || error) }; }
  return json_(out);
}

function json_(o) { return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON); }

function headerIndex_(sheet) {
  var headers = sheet.getRange(1, 1, 1, sheet.getLastColumn()).getValues()[0].map(function(h) { return String(h || '').trim(); }), idx = {};
  headers.forEach(function(h, i) { if (h) idx[h] = i; });
  return { headers: headers, idx: idx };
}

function writePaymentRow_(ss, p) {
  var code = String(p.code || ''), amount = Number(p.amount);
  if (!/^SSMPD-[0-9A-F]{6,}$/.test(code) || !(amount > 0) || !/^\d{4}-\d{2}-\d{2}$/.test(String(p.date || ''))) return { ok: false, error: 'bad payload' };
  var sheet = ss.getSheetByName(TX_SHEET);
  if (!sheet) return { ok: false, error: 'missing tab' };
  var h = headerIndex_(sheet), need = ['التاريخ', 'الوقت', 'النوع', 'القيمة (جم)', 'كود العملية', 'البيان', 'الشهر', 'ملاحظات', 'المصدر', 'حالة التحقق'];
  for (var k = 0; k < need.length; k++) if (!(need[k] in h.idx)) return { ok: false, error: 'missing column ' + need[k] };
  var last = sheet.getLastRow();
  if (last > 1) {
    var codes = sheet.getRange(2, h.idx['كود العملية'] + 1, last - 1, 1).getValues();
    for (var i = 0; i < codes.length; i++) if (String(codes[i][0]).trim() === code) return { ok: true, already: true, row: i + 2 };
  }
  var row = h.headers.map(function() { return ''; });
  row[h.idx['التاريخ']] = p.date; row[h.idx['الوقت']] = String(p.time || ''); row[h.idx['النوع']] = 'سداد';
  row[h.idx['القيمة (جم)']] = amount; row[h.idx['كود العملية']] = code; row[h.idx['البيان']] = String(p.description || 'سداد لمحمد من الداشبورد');
  row[h.idx['الشهر']] = String(p.month || String(p.date).slice(0, 7)); row[h.idx['ملاحظات']] = String(p.notes || '');
  row[h.idx['المصدر']] = 'الداشبورد'; row[h.idx['حالة التحقق']] = 'مؤكد';
  // keep any formula column (مفتاح التكرار) untouched: write only up to the last column we fill
  var lastCol = 0; need.forEach(function(n) { lastCol = Math.max(lastCol, h.idx[n] + 1); });
  sheet.getRange(last + 1, 1, 1, lastCol).setValues([row.slice(0, lastCol)]);
  return { ok: true, row: last + 1 };
}

function normParty_(s) {
  var t = String(s || '').toLowerCase();
  if (/clinido|clinidu|كلينيدو/.test(t)) return 'clinidu';
  if (/vezeeta|فيزيتا/.test(t)) return 'vezeeta';
  if (/akshef|اكشف|إكشف|أكشف/.test(t)) return 'akshef';
  if (/kafaret|كفارة|كفاره/.test(t)) return 'kafaret';
  return t.trim();
}

function writeClaimPaid_(ss, p) {
  var sheet = ss.getSheetByName(CLAIMS_SHEET);
  if (!sheet) return { ok: false, error: 'missing tab' };
  var h = headerIndex_(sheet), need = ['المنصة', 'رقم المطالبة', 'تاريخ السداد', 'المبلغ المسدد (جم)', 'طريقة السداد', 'آخر 4 أرقام / الحساب', 'المتبقي (جم)', 'الحالة', 'التفاصيل'];
  for (var k = 0; k < need.length; k++) if (!(need[k] in h.idx)) return { ok: false, error: 'missing column ' + need[k] };
  var code = String(p.code || '');
  if (!/^SSMPD-[0-9A-F]{6,}$/.test(code) || !(Number(p.paid_total) > 0)) return { ok: false, error: 'bad payload' };
  var values = sheet.getDataRange().getValues(), want = normParty_(p.platform), no = String(p.claim_no || '').trim();
  for (var i = 1; i < values.length; i++) {
    var r = values[i];
    if (normParty_(r[h.idx['المنصة']]) !== want || String(r[h.idx['رقم المطالبة']]).trim() !== no) continue;
    var details = String(r[h.idx['التفاصيل']] || '');
    var set = function(name, v) { sheet.getRange(i + 1, h.idx[name] + 1).setValue(v); };
    set('تاريخ السداد', String(p.paid_date || '')); set('المبلغ المسدد (جم)', Number(p.paid_total)); set('طريقة السداد', String(p.method || ''));
    set('آخر 4 أرقام / الحساب', String(p.account || '')); set('المتبقي (جم)', Number(p.remaining || 0)); set('الحالة', String(p.status || ''));
    if (details.indexOf(code) < 0) set('التفاصيل', (details ? details + ' | ' : '') + 'سداد من الداشبورد ' + code);
    return { ok: true, row: i + 1 };
  }
  return { ok: false, error: 'claim not found' };
}
