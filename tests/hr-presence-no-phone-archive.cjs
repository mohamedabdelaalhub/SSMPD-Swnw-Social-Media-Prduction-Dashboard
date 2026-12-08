// ci:fast
// Owner 2026-12-08 (rule 11, explicit removal order): «شيل الأرشيف من الحضور اللحظي». The «أرشيف الحضور بالموبايل (بالصور)» header
// button and the selfie thumbs that #1291 added to «الحضور اللحظي» are gone; the archive stays ONLY in «الإعدادات», exactly as before
// #1291 (SSMPDPhoneAttendance.mount → «حضور بالموبايل» + «أرشيف الحضور بالموبايل» → archive('all')). That settings button is
// pressed with the HR role in tests/hr-phone-attendance-dom.cjs.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const read = (f) => fs.readFileSync(path.join(ROOT, f), "utf8");
const hub = read("assets/js/hr/hr-attendance-hub.js"), presence = read("assets/js/hr/hr-presence.js"), pa = read("assets/js/hr/hr-phone-attendance.js"),
  nav = read("assets/js/hr/hr-navigation.js"), css = read("assets/css/hr-phone-attendance.css"), help = JSON.parse(read("assets/help/articles/hr-phone-attendance.json"));
// not in «الحضور اللحظي»
for (const [name, src] of [["hr-attendance-hub.js", hub], ["hr-presence.js", presence]]) {
  assert(!/SSMPDPhoneAttendance|data-pa-presence|data-pa-pthumb|أرشيف الحضور بالموبايل/.test(src), "no phone archive in «الحضور اللحظي» (" + name + ")");
}
assert(!/mountPresence|data-pa-presence|data-pa-pthumb|بالصور\)/.test(pa), "presence archive button / thumbs removed from hr-phone-attendance.js");
assert(!/pa-pthumb|data-pa-presence/.test(css), "their styles removed");
assert(!/الحضور اللحظي/.test(JSON.stringify(help)), "help no longer points to «الحضور اللحظي»");
// still in «الإعدادات», untouched
assert(nav.includes("if(manager&&w.SSMPDPhoneAttendance)w.SSMPDPhoneAttendance.mount(shells.settings);"), "settings entry mounted");
assert(pa.includes('<button type="button" class="btn ghost" data-pa-archive>أرشيف الحضور بالموبايل</button>') && pa.includes("c.querySelector('[data-pa-archive]').onclick = function () { archive('all'); };"), "settings archive button → archive('all')");
assert(/w\.SSMPDPhoneAttendance = \{ mountHome: mountHome, mount: mount, panel: panel, archive: archive \};/.test(pa), "exports as before #1291");
assert(help.steps.join(" ").includes("«أرشيف الحضور بالموبايل»"), "help still explains the archive");
console.log("PASS hr presence: no phone archive in «الحضور اللحظي» (owner 2026-12-08 «شيل الأرشيف من الحضور اللحظي»); archive kept in «الإعدادات» → archive('all').");
