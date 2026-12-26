// The server's answer to «المريض يدفع دلوقتي» (clinic_reception_arrival 'due' / 'shares', 20261224350000) for DOM tests with a made-up snapshot.
// share(o) = what the entity pays of a waiting service (default 0). The real function is tested in patient-pays-now-sql.cjs.
module.exports=function(snapshot,share){const r2=n=>Math.round(n*100)/100,S=()=>typeof snapshot==='function'?snapshot():snapshot;
 const one=id=>{const s=S(),v=(s.visits||[]).find(x=>x.id===id);if(!v)return null;const p=(s.patients||[]).find(x=>x.id===v.patient_id)||{};let waiting=0,payer=0;
  const lines=(s.orders||[]).filter(o=>o.visit_id===id&&o.status!=='cancelled').map(o=>{const net=o.entitlement_id?0:r2(o.price*(o.quantity||1)*(1-(o.discount||0)/100)),e=o.status==='ordered'&&share?+share(o)||0:0;if(o.status==='ordered'){waiting+=net-e;payer+=e;}return {order_id:o.id,name:o.snapshot&&o.snapshot.name,status:o.status,patient:r2(net-e),payer:e};});
  const due=(s.invoices||[]).filter(i=>i.visit_id===id&&+i.due>0),invoices=due.reduce((a,i)=>a+ +i.due,0),to_collect=r2(Math.max(0,waiting+invoices-(+p.credit||0)));
  return {visit_id:id,patient_id:v.patient_id,patient_name:p.name,file_no:p.file_no,lines,to_collect,invoice_ids:due.map(i=>i.id),credit:+p.credit||0,paid:0,patient_total:r2(waiting+invoices),payer_total:payer,
   pays_now:{to_collect,waiting:r2(waiting),invoices,payer,advance:Math.min(to_collect,r2(waiting))}};};
 return a=>{const p=a.p_payload||{};if(a.p_action==='shares')return {rows:[],visits:(p.visit_ids||[]).map(one).filter(Boolean).map(d=>({visit_id:d.visit_id,...d.pays_now}))};if(a.p_action==='due')return one(p.visit_id)||{visit_id:null,to_collect:0};return {rows:[]};};};
