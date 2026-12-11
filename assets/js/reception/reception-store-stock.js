/* «مخزن الصرف» shows whether the supply is there (owner 2026-12-11, via the main chat: «عايز في الاستقبال لما يجي يختار مخزن يظهر له
   الحالة، هل الصنف اللي هو بيدور عليه ده موجود ولا لا، بحيث ان هو يقدر يختار مخزن تاني»).
   - Every store in the list gets its state next to its name: «✓ موجود (90)» · «✗ مش موجود» · «⚠ مش كفاية (2)»; with several supplies
     «✓ كله موجود» or «✗ ناقص <name>» / «✗ ناقص 2 صنف».
   - Under the list, one line per supply for the chosen store, and where else it is: «موجود في «رئيسي أدوية» (12)».
   - Quantities come from clinic_reception_store_stock (mig 20261211400000): the real stock now, the same the server checks on «تنفيذ».
     No cost, no lot. If the function is missing or fails, nothing is shown and the list stays exactly as before.
   - Read-only: picking a store is still the person's choice; the server rules (allowed stores, enough stock) are unchanged.
   Used by «تنفيذ» (reception-services.js), «تنفيذ الكل» (reception-execute-all.js) and «مستلزمات الزيارة» (reception-visit-supplies.js). */
(function(w,d){'use strict';
var cache={},TTL=20000;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function num(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:3});}
function fetchStock(ws,ids){var key=ws+'|'+ids.slice().sort().join(','),hit=cache[key];if(hit&&Date.now()-hit.t<TTL)return hit.p;
 var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!ws)return Promise.reject(new Error('no client'));
 var p=Promise.resolve(c.rpc('clinic_reception_store_stock',{p_workspace:ws,p_items:ids})).then(function(r){if(!r||r.error)throw (r&&r.error)||new Error('no data');
  var map={};(r.data||[]).forEach(function(x){(map[x.item_id]=map[x.item_id]||{})[x.location_id]=+x.quantity||0;});return map;});
 cache[key]={t:Date.now(),p:p};p.catch(function(){delete cache[key];});return p;}
/* needs: [{id, name, qty}] (same item twice → one line) */
function merge(needs){var by={},out=[];(needs||[]).forEach(function(n){if(!n||!n.id)return;var q=Math.max(0,+n.qty||0);if(!by[n.id]){by[n.id]={id:n.id,name:n.name||'المستلزم',qty:0};out.push(by[n.id]);}by[n.id].qty+=q;});
 return out.filter(function(n){return n.qty>0;});}
function have(map,item,loc){return (map[item]&&map[item][loc])||0;}
/* the state of one store for the supplies: {ok, short:[need], label} */
function storeState(map,loc,needs){var short=needs.filter(function(n){return have(map,n.id,loc)<n.qty;});
 if(needs.length===1){var n=needs[0],a=have(map,n.id,loc);return {ok:!short.length,short:short,label:a>=n.qty?'✓ موجود ('+num(a)+')':a>0?'⚠ مش كفاية ('+num(a)+')':'✗ مش موجود'};}
 return {ok:!short.length,short:short,label:!short.length?'✓ كله موجود':short.length===1?'✗ ناقص '+short[0].name:'✗ ناقص '+short.length+' صنف'};}
function baseName(o){if(!o.hasAttribute('data-stk-name'))o.setAttribute('data-stk-name',o.textContent);return o.getAttribute('data-stk-name');}
function restore(sel){Array.prototype.forEach.call(sel.options,function(o){if(o.hasAttribute('data-stk-name')){o.textContent=o.getAttribute('data-stk-name');o.removeAttribute('data-stk-name');}o.removeAttribute('data-stk');});}
function lineHtml(map,n,loc,stores){var a=have(map,n.id,loc),else_=stores.filter(function(s){return s.id!==loc&&have(map,n.id,s.id)>=n.qty;}),
  where=else_.length?' — موجود في '+else_.map(function(s){return '«'+esc(s.name)+'» ('+num(have(map,n.id,s.id))+')';}).join('، '):'';
 if(!loc){var any=stores.filter(function(s){return have(map,n.id,s.id)>0;});
  return '<li class="'+(any.length?'stk-ok':'stk-no')+'"><b>'+esc(n.name)+'</b>'+(any.length?' — موجود في '+any.map(function(s){return '«'+esc(s.name)+'» ('+num(have(map,n.id,s.id))+')';}).join('، '):' — مش موجود في أي مخزن من دول')+'</li>';}
 if(a>=n.qty)return '<li class="stk-ok">✓ <b>'+esc(n.name)+'</b> — موجود هنا ('+num(a)+')</li>';
 if(a>0)return '<li class="stk-warn">⚠ <b>'+esc(n.name)+'</b> — مش كفاية هنا: '+num(a)+' من '+num(n.qty)+where+'</li>';
 return '<li class="stk-no">✗ <b>'+esc(n.name)+'</b> — مش موجود هنا'+(where||' ولا في أي مخزن تاني من دول')+'</li>';}
/* o: {root, select, workspace, needs:function()→[{id,name,qty}], watch:[elements whose children change]} → {refresh} */
function attach(o){var sel=o.select;if(!sel||!o.root||sel.__stk)return sel&&sel.__stk;
 var box=d.createElement('div');box.className='stk-box';box.setAttribute('data-stk-box','');box.setAttribute('role','status');box.hidden=true;
 var lab=sel.closest('label')||sel;lab.parentNode.insertBefore(box,lab.nextSibling);
 var state={map:null,needs:[],seq:0},timer=null;
 function stores(){return Array.prototype.filter.call(sel.options,function(x){return x.value;}).map(function(x){return {id:x.value,name:baseName(x),o:x};});}
 function paint(){if(!sel.isConnected)return;var needs=state.needs,map=state.map;
  if(!map||!needs.length){restore(sel);box.hidden=true;box.innerHTML='';return;}
  var list=stores();list.forEach(function(s){var st=storeState(map,s.id,needs);s.o.textContent=s.name+' — '+st.label;s.o.setAttribute('data-stk',st.ok?'ok':'short');});
  var loc=sel.value,head=loc?'المستلزمات في المخزن ده':'المستلزمات موجودة فين';
  box.innerHTML='<p class="stk-h">'+head+'</p><ul>'+needs.map(function(n){return lineHtml(map,n,loc,list);}).join('')+'</ul>';box.hidden=false;
  box.setAttribute('data-stk-state',!loc?'none':storeState(map,loc,needs).ok?'ok':'short');}
 function refresh(){var needs=merge(o.needs());state.needs=needs;var my=++state.seq;
  if(!needs.length){state.map=null;paint();return Promise.resolve();}
  return fetchStock(o.workspace,needs.map(function(n){return n.id;})).then(function(map){if(my!==state.seq)return;state.map=map;paint();},function(){if(my!==state.seq)return;state.map=null;paint();});}
 function soon(){clearTimeout(timer);timer=setTimeout(refresh,200);}
 sel.addEventListener('change',paint);
 sel.addEventListener('focus',function(){if(state.needs.length)refresh();});/* stale after 20 s → read again when the list is opened */
 o.root.addEventListener('input',function(e){if(e.target!==sel)soon();});o.root.addEventListener('change',function(e){if(e.target!==sel)soon();});
 if(w.MutationObserver)(o.watch||[]).forEach(function(el){if(el)new w.MutationObserver(soon).observe(el,{childList:true});});
 sel.__stk={refresh:refresh,paint:paint};refresh();return sel.__stk;}
function itemName(c,id){var i=((c&&c.data&&c.data.items)||[]).filter(function(x){return x.id===id;})[0];return i?i.name:'';}
/* «تنفيذ» (one service): the lines editor */
function execute(r,c){if(!r||!c)return null;var sel=r.querySelector('[name="location_id"]'),lines=r.querySelector('[data-rx-lines]');if(!sel||!lines)return null;
 return attach({root:r,select:sel,workspace:c.workspace,watch:[lines],needs:function(){return Array.prototype.map.call(lines.querySelectorAll('.rx-line-editor'),function(row){var it=row.querySelector('[data-field="item_id"]'),q=row.querySelector('[data-field="quantity"]');return {id:it&&it.value,name:itemName(c,it&&it.value),qty:q?q.value:0};});}});}
/* «تنفيذ الكل»: the session supplies */
function executeAll(root,c){if(!root||!c)return null;var sel=root.querySelector('[name="location_id"]'),mats=root.querySelector('[data-xall-mats]');if(!sel||!mats)return null;
 return attach({root:root,select:sel,workspace:c.workspace,watch:[mats],needs:function(){return Array.prototype.map.call(mats.querySelectorAll('[data-xall-mat]'),function(row){var id=row.getAttribute('data-xall-mat'),q=row.querySelector('[data-xall-qtyin]');return {id:id,name:itemName(c,id),qty:q?q.value:0};});}});}
/* «مستلزمات الزيارة» → «إضافة مستلزم» */
function visitSupply(root,c,items){if(!root||!c)return null;var sel=root.querySelector('[data-vs-loc]');if(!sel)return null;
 return attach({root:root.querySelector('[data-vs-add]')||root,select:sel,workspace:c.workspace,needs:function(){var it=root.querySelector('[data-vs-item]'),q=root.querySelector('[data-vs-qty]'),id=it&&it.value,
  x=(items||[]).filter(function(i){return i.id===id;})[0];return [{id:id,name:x?x.name:itemName(c,id),qty:q?q.value:0}];}});}
w.SSMPDStoreStock={attach:attach,execute:execute,executeAll:executeAll,visitSupply:visitSupply,_t:{merge:merge,storeState:storeState,clear:function(){cache={};}}};
(function(){if(d.getElementById('stk-style'))return;var s=d.createElement('style');s.id='stk-style';s.textContent=
 '.stk-box{border:1px solid #D5DEEE;border-radius:12px;padding:8px 12px;margin:4px 0 8px;font-size:13px;line-height:1.8;background:#F7F9FD}'+
 '.stk-box[data-stk-state="short"]{background:#FFF8EC;border-color:#F5D9A8}.stk-box .stk-h{margin:0 0 2px;color:#5b6577;font-size:12px}'+
 '.stk-box ul{list-style:none;margin:0;padding:0}.stk-box li{overflow-wrap:anywhere}.stk-ok{color:var(--c-positive,#00B0BD)}.stk-warn{color:#C2410C}.stk-no{color:#D0402A}'+
 '.stk-box b{color:#16212E;font-weight:600}.rx-form>.stk-box,.xall-f>.stk-box{grid-column:1/-1}';d.head.appendChild(s);})();
})(window,document);
