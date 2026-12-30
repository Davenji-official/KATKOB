create table if not exists gateway_routes(reference text primary key, gateway text not null check (gateway in ('plopplop','freda')), created_at timestamptz not null default now());
alter table gateway_routes enable row level security;
insert into gateway_routes(reference,gateway) select reference,'plopplop' from withdrawal_requests where status in ('en_attente','en_traitement') on conflict do nothing;
insert into application_settings(key,value) values('gateway_choice','{"deposit":"plopplop","withdrawal":"plopplop"}') on conflict (key) do nothing;
-- Frais minimums (modifiables ici)
insert into application_settings(key,value) values('fee_floors',
 '{"freda":{"deposit_pct":7,"deposit_fixed_htg":10,"withdrawal_pct":8},"plopplop":{"deposit_pct":0,"deposit_fixed_htg":0,"withdrawal_pct":4},"card_fund":{"pct":3,"fixed_usd":2}}') on conflict (key) do nothing;

create or replace function active_gateway() returns text language sql stable security definer set search_path=public as
$$ select coalesce((select value->>'withdrawal' from application_settings where key='gateway_choice'),'plopplop') $$;

create or replace function admin_gateway_choice(p_deposit text default null,p_withdrawal text default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare g text := coalesce(p_withdrawal,p_deposit); v jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if g in ('plopplop','freda') then
    insert into application_settings(key,value) values('gateway_choice',jsonb_build_object('deposit',g,'withdrawal',g))
      on conflict (key) do update set value=excluded.value, updated_at=now();
    perform audit('gateway_choice','application_settings','gateway',g);
  end if;
  select value into v from application_settings where key='gateway_choice';
  return v;
end $$;

create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric language plpgsql stable security definer set search_path=public as $$
declare v numeric; d numeric; f jsonb; x jsonb;
begin
  v := quote_fee_base(p_type,p_amount,p_currency);
  if v>0 and auth.uid() is not null then
    d := coupon_percent(auth.uid(),p_type);
    if d>0 then v := round(v - v*d/100, 2); end if;
  end if;
  select value into f from application_settings where key='fee_floors';
  if f is null or p_amount<=0 then return v; end if;
  x := f->active_gateway();
  if p_type='deposit' and (x->>'deposit_pct')::numeric>0 then
    v := greatest(v, round(p_amount*(x->>'deposit_pct')::numeric/100 + (x->>'deposit_fixed_htg')::numeric / case when p_currency='USD' then 130 else 1 end, 2));
  elsif p_type='withdrawal' then
    v := greatest(v, round(p_amount*(x->>'withdrawal_pct')::numeric/100, 2));
  elsif p_type='card_fund' and p_currency='USD' then
    v := greatest(v, round(p_amount*(f->'card_fund'->>'pct')::numeric/100 + (f->'card_fund'->>'fixed_usd')::numeric, 2));
  end if;
  return v;
end $$;
grant execute on function active_gateway(), admin_gateway_choice(text,text) to authenticated;
