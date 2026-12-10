/* «خدمات الإقامة الداخلية — مستشفى زمزم» (Zamzam step 2, owner 2026-12-09 «تمام كمل»): a placeholder tab for super_admin + general_manager only.
   Read-only text — no data, no RPC, no writes. Each part appears here only after the owner approves it. */
(function(w,d){'use strict';
var PARTS=['لوحة الأسرّة','دخول جديد والحجز','ملف الحالة والحساب المفتوح','العمليات','الفاتورة وإذن الخروج','الموافقات والمطالبات'];
var CSS='.ips-wrap{max-width:760px;margin:16px auto;padding:0 16px;box-sizing:border-box}'+
'.ips-card{position:relative;background:var(--c-surface,#fff);border:1px solid rgba(15,54,157,.14);border-radius:16px;padding:22px 20px 20px;box-shadow:0 6px 22px rgba(22,33,46,.06)}'+
'.ips-head{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}'+
'.ips-title{margin:0;font-size:1.25rem;line-height:1.5;color:#0F369D;overflow-wrap:anywhere}'+
'.ips-close{flex:0 0 auto;width:40px;height:40px;border-radius:50%;border:1px solid rgba(15,54,157,.2);background:#fff;color:#16212E;font-size:1.2rem;line-height:1;cursor:pointer}'+
'.ips-close:focus-visible{outline:2px solid #0F369D;outline-offset:2px}'+
'.ips-lead{margin:10px 0 16px;color:#16212E;line-height:1.8}'+
'.ips-sub{margin:0 0 8px;font-size:.95rem;color:#16212E;opacity:.75}'+
'.ips-parts{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:8px}'+
'.ips-parts li{padding:12px 14px;border-radius:12px;background:rgba(15,54,157,.05);color:#16212E;line-height:1.6;overflow-wrap:anywhere}'+
'.ips-parts li span{display:inline-block;min-width:22px;color:#0F369D;font-weight:700}';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function style(){if(d.getElementById('ips-style'))return;var s=d.createElement('style');s.id='ips-style';s.textContent=CSS;d.head.appendChild(s);}
function close(){var B=w.SSMPDBackNav;if(B&&B.canBack&&B.canBack()&&B.back())return;if(w.SSMPDGotoTab)w.SSMPDGotoTab('home');}
function render(container){if(!container)return;style();
 container.innerHTML='<section class="ips-wrap" data-inpatient-services><div class="ips-card">'+
  '<div class="ips-head"><h2 class="ips-title">خدمات الإقامة الداخلية — مستشفى زمزم</h2>'+
  '<button type="button" class="ips-close" data-ips-close aria-label="قفل" title="قفل">✕</button></div>'+
  '<p class="ips-lead">الشاشة دي بتتجهز خطوة بخطوة. أول ما كل جزء يتعتمد هيظهر هنا.</p>'+
  '<p class="ips-sub">الأجزاء الجاية:</p><ol class="ips-parts">'+PARTS.map(function(p,i){return '<li><span>'+(i+1)+'.</span> '+esc(p)+'</li>';}).join('')+'</ol>'+
 '</div></section>';
 container.querySelector('[data-ips-close]').onclick=close;}
w.SSMPDInpatientServices={render:render,parts:PARTS.slice()};
})(window,document);
