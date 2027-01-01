-- Takes 20270103710000 out. The approved names go with it; no prescription was ever changed by it.
begin;
-- >>> body >>>
set local lock_timeout = '5s';
drop function if exists public.rx_drug_names_op(text, jsonb);
drop table if exists public.rx_drug_names, public.rx_drug_names_settings;
drop function if exists public.rx_name_key(text);
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
