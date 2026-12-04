/* Click counts under the usage-ranked buttons (owner 2026-12-04 «عدد الضغطات يظهر لي وللسوبر ادمن، ماشي موافق»).
   Shown to super_admin only (the owner's role). Any other role: no request is sent and nothing is drawn (rule 9).
   Reads public.ui_usage_counts (20261205280000): last 30 days, all roles, from the heatmap. The keys are the same ones
   usage-heatmap.js records for these buttons: data-rx-action → «rxAction:<key>», data-nh-action → «nhAction:<key>».
   Only adds a small grey line under each button; nothing is moved, hidden or re-gated. */
(function(w,d){'use strict';
if(w.SSMPDUsageCounts)return;
var DAYS=30,TTL=600000,SEL='.rx-top-btn[data-rx-action],.rx-tl-rest [data-rx-action],[data-nh-action]';
var cache={},stamp=0,pending=null,timer=null;
function admin(){return w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;}
function allowed(){var a=admin();if(!a)return false;if(w.SSMPDRoles&&w.SSMPDRoles.hasRole)return !!w.SSMPDRoles.hasRole(a,'super_admin');return a.role==='super_admin';}
function key(b){var v=b.getAttribute('data-rx-action');if(v)return 'rxAction:'+v;v=b.getAttribute('data-nh-action');return v?'nhAction:'+v:'';}
function rpc(keys){var db=w.SSMPDDb&&w.SSMPDDb.client;if(!db||!db.rpc)return Promise.resolve({});
 return db.rpc('ui_usage_counts',{p_elements:keys,p_days:DAYS}).then(function(r){return r&&!r.error&&r.data&&typeof r.data==='object'?r.data:{};},function(){return {};});}
function label(n){return Number(n||0).toLocaleString('en-US')+' ضغطة';}
function paint(){if(!allowed())return;
 d.querySelectorAll(SEL).forEach(function(b){var k=key(b);if(!k||!(k in cache))return;var t=label(cache[k]),s=b.querySelector('[data-uc]');
  if(!s){s=d.createElement('small');s.className='uc-n';s.setAttribute('data-uc','');s.title='عدد الضغطات آخر '+DAYS+' يوم (كل الموظفين) — ظاهر للمالك والسوبر أدمن بس';b.appendChild(s);}
  if(s.textContent!==t)s.textContent=t;});}
function refresh(){if(!allowed())return Promise.resolve();
 var keys={};d.querySelectorAll(SEL).forEach(function(b){var k=key(b);if(k)keys[k]=1;});var list=Object.keys(keys).slice(0,200);
 var missing=list.filter(function(k){return !(k in cache);});
 if(!list.length||(!missing.length&&Date.now()-stamp<TTL)){paint();return Promise.resolve();}
 if(pending)return pending;
 pending=rpc(list).then(function(data){list.forEach(function(k){cache[k]=Number(data[k]||0);});stamp=Date.now();pending=null;paint();},function(){pending=null;});
 return pending;}
function soon(){if(!allowed())return;clearTimeout(timer);timer=setTimeout(refresh,250);}
if(w.MutationObserver)new MutationObserver(function(ms){for(var i=0;i<ms.length;i++){var n=ms[i].target;if(n&&n.nodeType===1&&n.hasAttribute&&n.hasAttribute('data-uc'))continue;soon();return;}}).observe(d.documentElement,{childList:true,subtree:true});
w.SSMPDUsageCounts={refresh:refresh,_t:{allowed:allowed,key:key,cache:cache,reset:function(){for(var k in cache)delete cache[k];stamp=0;}}};
})(window,document);
