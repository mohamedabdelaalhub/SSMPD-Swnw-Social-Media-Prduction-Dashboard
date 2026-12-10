CREATE OR REPLACE FUNCTION clinic_reception.payment_numbering()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare live boolean; pf clinic_reception.payment_proofs%rowtype;
begin
  select mode = 'live' into live from clinic_reception.workspaces where id = new.workspace_id;
  new.receipt_no := clinic_reception.next_doc_no(case when live then 'RC' else 'T-RC' end);
  if new.method <> 'cash' and new.proof_path is null then
    select * into pf from clinic_reception.payment_proofs
     where workspace_id = new.workspace_id and admin_id = new.created_by and reference = trim(new.reference) and payment_id is null and created_at > now() - interval '12 hours'
     order by created_at desc limit 1 for update;
    if found then
      new.proof_path := pf.path;
    elsif live then
      raise exception 'ارفع صورة إيصال الماكينة أو التحويل واكتب رقم العملية قبل الحفظ';
    end if;
  end if;
  return new;
end $function$
