-- whatsapp_outbox_api('templates') failed through PostgREST: the authenticator role preloads pg_safeupdate,
-- which rejects DELETE without WHERE. Same function, only 'delete from ops_private.whatsapp_templates' gets 'where true'.
begin;
CREATE OR REPLACE FUNCTION public.whatsapp_outbox_api(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'ops_private'
AS $function$
declare v_id uuid; v_status text; v_out jsonb; r ops_private.whatsapp_outbox;
begin
  perform ops_private.whatsapp_outbox_sweep();
  if p_action = 'lease' then
    with picked as (
      select id from ops_private.whatsapp_outbox where status = 'queued' order by created_at
       limit least(greatest(coalesce((p_payload->>'limit')::int, 10), 1), 20) for update skip locked),
    upd as (
      update ops_private.whatsapp_outbox o set status = 'leased', leased_at = now(), attempts = attempts + 1
        from picked where o.id = picked.id
      returning o.id, o.type, o.wa_id, o.text, o.template_name, o.template_language, o.sent_by, o.created_at)
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', id, 'type', type, 'wa_id', wa_id, 'text', text,
             'template_name', template_name, 'template_language', template_language, 'sent_by', sent_by)) order by created_at), '[]'::jsonb)
      into v_out from upd;
    return jsonb_build_object('ok', true, 'commands', v_out);
  end if;

  if p_action = 'templates' then
    if jsonb_typeof(p_payload->'templates') <> 'array' then return jsonb_build_object('ok', false, 'reason', 'templates'); end if;
    delete from ops_private.whatsapp_templates where true;
    insert into ops_private.whatsapp_templates (name, language, category, body)
    select distinct on (left(t->>'name', 120), left(t->>'language', 20))
           left(t->>'name', 120), left(t->>'language', 20), left(t->>'category', 40), left(coalesce(t->>'text', ''), 1024)
      from jsonb_array_elements(p_payload->'templates') t
     where coalesce(t->>'name', '') <> '' and coalesce(t->>'language', '') <> '';
    return jsonb_build_object('ok', true);
  end if;

  if p_action = 'ack' then
    begin v_id := (p_payload->>'id')::uuid; exception when others then v_id := null; end;
    v_status := p_payload->>'status';
    if v_id is null or v_status not in ('sent', 'failed', 'window_closed') then return jsonb_build_object('ok', false, 'reason', 'id/status'); end if;
    update ops_private.whatsapp_outbox set status = v_status, error = left(p_payload->>'error', 300), done_at = now()
     where id = v_id and status = 'leased' returning * into r;
    if not found then return jsonb_build_object('ok', false, 'reason', 'not leased'); end if;
    if v_status = 'sent' then
      -- who answers this conversation now (the agent's own mirror carries it too; this makes the chip flip at once)
      update public.social_messages set bot_state = case when r.type = 'return' then 'ai' else 'human' end, updated_at = now()
       where id = (select id from public.social_messages where conversation_id = r.conversation_id order by sent_at desc nulls last limit 1);
    end if;
    return jsonb_build_object('ok', true);
  end if;
  return jsonb_build_object('ok', false, 'reason', 'action');
end $function$;
commit;
