create table if not exists gateway_routes(reference text primary key, gateway text not null check (gateway in ('plopplop','freda')), created_at timestamptz not null default now());
alter table gateway_routes enable row level security;
-- Les retraits déjà en attente restent chez PlopPlop.
insert into gateway_routes(reference,gateway) select reference,'plopplop' from withdrawal_requests where status in ('en_attente','en_traitement') on conflict do nothing;
insert into application_settings(key,value) values('gateway_choice','{"deposit":"plopplop","withdrawal":"plopplop"}') on conflict (key) do nothing;

create or replace function admin_gateway_choice(p_deposit text default null,p_withdrawal text default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_deposit in ('plopplop','freda') then update application_settings set value=jsonb_set(value,'{deposit}',to_jsonb(p_deposit)) where key='gateway_choice'; perform audit('gateway_choice','application_settings','deposit',p_deposit); end if;
  if p_withdrawal in ('plopplop','freda') then update application_settings set value=jsonb_set(value,'{withdrawal}',to_jsonb(p_withdrawal)) where key='gateway_choice'; perform audit('gateway_choice','application_settings','withdrawal',p_withdrawal); end if;
  select value into v from application_settings where key='gateway_choice';
  return v;
end $$;
grant execute on function admin_gateway_choice(text,text) to authenticated;
