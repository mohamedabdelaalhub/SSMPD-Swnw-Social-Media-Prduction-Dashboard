// The real HR «حساب مرتب» window (hr-payroll-workspace.js calculate()) on a fake server — every stylesheet of index.html in order, the
// HR scripts the HR screen uses (workforce-prices + hr-payroll-workspace + hr-navigation), fake employees («موظف تجربة 1»), no database.
// Same fake data as docs/guides/expenses-guide-v2/shots.cjs. page(opts) → an HTML string (asset URLs under opts.base, default '/').
// With opts.auto the page opens «المالية» ← «الرواتب والاستحقاقات» ← «حساب مرتب من الحضور», picks the employee and presses
// «حساب من السجلات المعتمدة» by itself (for docs/ui-references/tools/layout-check.cjs, which can press one button only).
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..');
const EMP = ['موظف تجربة 1', 'موظف تجربة 2'];
function css() { return [...fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }
function page(opts = {}) {
  const base = opts.base || '/', role = opts.role || 'super_admin';
  const people = EMP.map((n, i) => ({ id: 'p' + (i + 1), admin_id: 'a' + (i + 1), full_name: n, code: 'EMP-00010' + (i + 1), kind: 'employee', status: 'active', revision: 1, leave_balance: 5 }));
  const calc = { person_id: 'p1', subject: 'EMP-000101', contract_id: 'ec1', month: '2026-11-01', base: 6000, approved_shifts: 24, late_minutes: 35, absent_shifts: 0, overtime_hours: 4, bonus: 300,
    commission: 0, guaranteed_minimum: true, doctor_commission: 0, guarantee_offset: 0, unpaid_leave_days: 1, unpaid_leave_deduction: 200, early_leave_minutes: 12, early_leave_deduction: 18,
    allowance: 450, salary_deduction: 288, pre_tax_net: 6162, scope: 'من الحضور المعتمد والبنود المعتمدة للشهر ده.' };
  const auto = opts.auto ? `(async()=>{const s=ms=>new Promise(r=>setTimeout(r,ms));await s(400);document.querySelector('[data-hr-group="money"]').click();await s(150);document.querySelector('[data-hr-open="payroll"]').click();await s(200);
    document.querySelector('[data-hrp="calculate"]').click();await s(250);const f=document.querySelector('.wp-modal form');f.elements.person_id.value='p1';f.elements.person_id.dispatchEvent(new Event('change',{bubbles:true}));
    f.querySelector('[data-hrp="calc-now"]').click();await s(300);document.body.setAttribute('data-calc-ready','');})();` : '';
  return `<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
${css().map(c => `<link rel="stylesheet" href="${base}${c}">`).join('\n')}</head><body><main id="view-container" style="padding:12px"></main>
<script>window.calls=[];window.SSMPDAuth={currentAdmin:{id:'hr',name:'موارد بشرية تجربة',role:${JSON.stringify(role)},has_hr_access:true}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};
window.HRD={can_manage:true,people:${JSON.stringify(people)},requests:[],attendance:[],documents:[],accounts:[],doctor_keys:[],employee_keys:[]};window.CALC=${JSON.stringify(calc)};
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{calls.push(fn);(window.sent=window.sent||{})[fn]=a;
 if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_payroll_calculate')return {data:CALC};
 if(fn==='hr_insurance_deduction')return {data:{insurance:660,items:[{type:'social',number:'S-0001',employee_deduction:660}]}};
 if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
 return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};</script>
<script src="${base}assets/js/latin-digits.js"></script><script src="${base}assets/js/roles.js"></script>
<script>{const R=window.SSMPDRoles,a=R.canModuleAction;R.canModuleAction=(x,m,y)=>m==='accounting'?true:a(x,m,y);}</script>
<script src="${base}assets/js/finance/finance-charge-month.js"></script><script src="${base}assets/js/hr/workforce-prices.js"></script><script src="${base}assets/js/hr/hr-payroll-workspace.js"></script><script src="${base}assets/js/hr/hr-navigation.js"></script>
<script>SSMPDHumanResources.render(document.querySelector('main'));${auto}</script></body></html>`;
}
module.exports = { page, ROOT };
