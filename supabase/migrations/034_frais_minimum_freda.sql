-- Quand Freda Pay est active, les frais de dépôt et de retrait ne descendent jamais sous ces planchers.
insert into application_settings(key,value) values('freda_floor','{"deposit_pct":7,"deposit_fixed_htg":10,"withdrawal_pct":8}') on conflict (key) do nothing;

create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric language plpgsql stable security definer set search_path=public as $$
declare v numeric; d numeric; f jsonb; g text;
begin
  v := quote_fee_base(p_type,p_amount,p_currency);
  if v>0 and auth.uid() is not null then
    d := coupon_percent(auth.uid(),p_type);
    if d>0 then v := round(v - v*d/100, 2); end if;
  end if;
  if p_type in ('deposit','withdrawal') and p_amount>0 then
    select value->>p_type into g from application_settings where key='gateway_choice';
    if g='freda' then
      select value into f from application_settings where key='freda_floor';
      if p_type='deposit' then
        v := greatest(v, round(p_amount*(f->>'deposit_pct')::numeric/100 + (f->>'deposit_fixed_htg')::numeric / case when p_currency='USD' then 130 else 1 end, 2));
      else
        v := greatest(v, round(p_amount*(f->>'withdrawal_pct')::numeric/100, 2));
      end if;
    end if;
  end if;
  return v;
end $$;
