-- KATKOB 020 — Taux de change de départ, saisie en USD (dépôt/retrait), codes promo, ambiance de saison,
-- et correction de admin_set_setting (réglages autorisés). À exécuter APRÈS 019. Idempotent.

-- =====================================================================================
-- 0) admin_set_setting: ajoute 'convert_rates' (conversion HTG/USD) et 'seasonal_theme' (ambiance) aux réglages autorisés
-- =====================================================================================
create or replace function admin_set_setting(p_key text,p_value jsonb,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_key not in ('branding','maintenance','referral_rules','referral_launch_months','points_rules','official_channels','support_hours','convert_rates','seasonal_theme') then raise exception 'INVALID_SETTING'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  insert into application_settings(key,value) values(p_key,p_value) on conflict(key) do update set value=excluded.value, updated_at=now();
  perform audit('setting','application_settings',p_key,p_reason,jsonb_build_object('value',p_value));
end $$;

insert into application_settings(key,value,description) values
 ('seasonal_theme','{"mode":"off","event":"noel"}'::jsonb,'Ambiance de saison: mode auto | manual | off ; event = identifiant en mode manual')
on conflict (key) do nothing;

-- =====================================================================================
-- 1) TAUX DE CHANGE DE DÉPART (uniquement s'il n'en existe aucun d'actif) — à modifier ensuite dans Admin > Cartes
--    Dépôt: 125 HTG pour 1 USD (test). Retrait: 120 HTG pour 1 USD (valeur de test).
-- =====================================================================================
do $$
declare ch text; d text; v int;
begin
  foreach ch in array array['moncash','natcash'] loop
    foreach d in array array['deposit','withdrawal'] loop
      if not exists(select 1 from fx_rates where channel=ch and direction=d and active) then
        select coalesce(max(version),0)+1 into v from fx_rates where channel=ch and direction=d;
        insert into fx_rates(channel,direction,rate,version,reason,active)
        values(ch,d,case when d='deposit' then 125 else 120 end,v,'Taux de test initial (à modifier dans Admin > Cartes)',true);
      end if;
    end loop;
  end loop;
end $$;

-- =====================================================================================
-- 2) SAISIE EN USD: le client indique les USD voulus; on calcule les HTG à payer (dépôt) ou à recevoir (retrait)
--    Les HTG sont des gourdes entières. Le résultat est celui de quote_conversion, plus paid_amount / paid_currency.
-- =====================================================================================
create or replace function quote_conversion_target(p_channel text,p_direction text,p_wallet_amount numeric,p_wallet_cur text) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare v_rate numeric; h numeric; q jsonb; wa numeric; tw numeric; i int;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_direction not in ('deposit','withdrawal') then raise exception 'INVALID_AMOUNT'; end if;
  if p_wallet_cur not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  if p_wallet_amount is null or p_wallet_amount<=0 then raise exception 'INVALID_AMOUNT'; end if;
  v_rate := case when p_wallet_cur='HTG' then 1 else get_fx(p_channel,p_direction) end;
  if v_rate is null then raise exception 'FX_RATE_MISSING'; end if;
  if p_direction='deposit' then
    h := ceil(p_wallet_amount*v_rate);
    for i in 1..25 loop
      q := quote_conversion(p_channel,'deposit',h,'HTG',p_wallet_cur);
      wa := (q->>'wallet_amount')::numeric;
      exit when wa >= p_wallet_amount;
      h := h + greatest(ceil((p_wallet_amount-wa)*v_rate),1);
    end loop;
    if wa is null or wa < p_wallet_amount then raise exception 'CONVERT_UNAVAILABLE'; end if;
  else
    h := floor(p_wallet_amount*v_rate);
    for i in 1..25 loop
      if h<=0 then raise exception 'INVALID_AMOUNT'; end if;
      q := quote_conversion(p_channel,'withdrawal',h,'HTG',p_wallet_cur);
      tw := (q->>'total_wallet')::numeric;
      exit when tw <= p_wallet_amount;
      h := h - greatest(floor((tw-p_wallet_amount)*v_rate),1);
    end loop;
    if tw is null or tw > p_wallet_amount then raise exception 'CONVERT_UNAVAILABLE'; end if;
  end if;
  return q || jsonb_build_object('paid_amount',h,'paid_currency','HTG');
end $$;
revoke all on function quote_conversion_target(text,text,numeric,text) from public, anon;
grant execute on function quote_conversion_target(text,text,numeric,text) to authenticated, service_role;

-- =====================================================================================
-- 3) CODES PROMO: réduction en % sur les FRAIS, sur tous les services ou certains types, pendant N jours après activation
--    Types de frais: transfer, deposit, withdrawal, card_fund, card_withdraw, convert, merchant_payment, bulk_payment, service_*
-- =====================================================================================
create table if not exists coupons(
  code text primary key,
  description text,
  percent numeric(5,2) not null check (percent>0 and percent<=100),
  applies_to text[],                                   -- null = tous les services
  valid_days int not null default 30 check (valid_days>0),
  starts_at timestamptz, ends_at timestamptz,
  max_activations int, activations int not null default 0,
  per_user_limit int not null default 1 check (per_user_limit>0),
  active boolean not null default true,
  created_at timestamptz not null default now());
create table if not exists user_coupons(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  code text not null references coupons(code),
  activated_at timestamptz not null default now(),
  expires_at timestamptz not null);
create index if not exists ix_user_coupons_user on user_coupons(user_id,expires_at);
alter table coupons enable row level security;
alter table user_coupons enable row level security;
drop policy if exists own_select on user_coupons;
create policy own_select on user_coupons for select to authenticated using (user_id=auth.uid());
drop policy if exists admin_select on coupons;
create policy admin_select on coupons for select to authenticated using (is_admin());

create or replace function coupon_percent(p_uid uuid,p_type text) returns numeric
language sql stable security definer set search_path=public as $$
  select coalesce(max(c.percent),0)
  from user_coupons u join coupons c on c.code=u.code
  where u.user_id=p_uid and u.expires_at>now() and c.active
    and (c.applies_to is null or exists(select 1 from unnest(c.applies_to) a where p_type like replace(a,'*','%')))
$$;

-- quote_fee d'origine (phase de lancement incluse) conservée sous le nom quote_fee_base
create or replace function quote_fee_base(p_type text,p_amount numeric,p_currency text) returns numeric
language plpgsql stable security definer set search_path=public as $$
declare f record; v numeric; v_launch boolean:=in_launch_phase();
begin
  select * into f from fee_schedules
   where tx_type=p_type and active and (currency=p_currency or currency is null)
     and (phase is null or (phase='launch')=v_launch)
   order by (currency is not null) desc, version desc limit 1;
  if not found then return 0; end if;
  v := round(p_amount*f.percent/100 + f.fixed, 2);
  if v<f.min_fee then v:=f.min_fee; end if;
  if f.max_fee is not null and v>f.max_fee then v:=f.max_fee; end if;
  return v;
end $$;

-- quote_fee = frais de base moins la réduction du code promo actif du client connecté
create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric
language plpgsql stable security definer set search_path=public as $$
declare v numeric; d numeric;
begin
  v := quote_fee_base(p_type,p_amount,p_currency);
  if v>0 and auth.uid() is not null then
    d := coupon_percent(auth.uid(),p_type);
    if d>0 then v := round(v - v*d/100, 2); end if;
  end if;
  return v;
end $$;

create or replace function redeem_coupon(p_code text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); c coupons; n int; v_exp timestamptz;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  select * into c from coupons where code=upper(trim(coalesce(p_code,''))) for update;
  if not found or not c.active then raise exception 'COUPON_INVALID'; end if;
  if (c.starts_at is not null and c.starts_at>now()) or (c.ends_at is not null and c.ends_at<now()) then raise exception 'COUPON_EXPIRED'; end if;
  if c.max_activations is not null and c.activations>=c.max_activations then raise exception 'COUPON_EXHAUSTED'; end if;
  select count(*) into n from user_coupons where user_id=uid and code=c.code;
  if n>=c.per_user_limit then raise exception 'COUPON_ALREADY_USED'; end if;
  v_exp := now()+make_interval(days=>c.valid_days);
  insert into user_coupons(user_id,code,expires_at) values(uid,c.code,v_exp);
  update coupons set activations=activations+1 where code=c.code;
  perform notify(uid,'promo','Code promo activé','Réduction de '||c.percent::text||' % sur vos frais jusqu''au '||to_char(v_exp,'DD/MM/YYYY')||'.');
  return jsonb_build_object('ok',true,'code',c.code,'percent',c.percent,'applies_to',to_jsonb(c.applies_to),'expires_at',v_exp);
end $$;

create or replace function my_coupons() returns jsonb
language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('code',u.code,'percent',c.percent,'applies_to',to_jsonb(c.applies_to),'expires_at',u.expires_at,'description',c.description) order by u.expires_at),'[]'::jsonb)
  from user_coupons u join coupons c on c.code=u.code
  where u.user_id=auth.uid() and u.expires_at>now()
$$;

create or replace function admin_list_coupons() returns jsonb
language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from coupons c),'[]'::jsonb);
end $$;

create or replace function admin_upsert_coupon(p_code text,p_description text,p_percent numeric,p_applies_to text[],p_valid_days int,p_ends_at timestamptz,p_max_activations int,p_per_user int,p_active boolean,p_reason text) returns void
language plpgsql security definer set search_path=public as $$
declare v_code text:=upper(trim(coalesce(p_code,'')));
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  if v_code !~ '^[A-Z0-9_-]{3,20}$' then raise exception 'COUPON_INVALID'; end if;
  insert into coupons(code,description,percent,applies_to,valid_days,ends_at,max_activations,per_user_limit,active)
  values(v_code,p_description,p_percent,p_applies_to,greatest(coalesce(p_valid_days,30),1),p_ends_at,p_max_activations,greatest(coalesce(p_per_user,1),1),coalesce(p_active,true))
  on conflict (code) do update set description=excluded.description, percent=excluded.percent, applies_to=excluded.applies_to,
     valid_days=excluded.valid_days, ends_at=excluded.ends_at, max_activations=excluded.max_activations,
     per_user_limit=excluded.per_user_limit, active=excluded.active;
  perform audit('coupon','coupons',v_code,p_reason,jsonb_build_object('percent',p_percent,'applies_to',p_applies_to,'active',coalesce(p_active,true)));
end $$;

revoke all on function redeem_coupon(text), my_coupons(), admin_list_coupons(), admin_upsert_coupon(text,text,numeric,text[],int,timestamptz,int,int,boolean,text) from public, anon;
grant execute on function redeem_coupon(text), my_coupons(), admin_list_coupons(), admin_upsert_coupon(text,text,numeric,text[],int,timestamptz,int,int,boolean,text) to authenticated, service_role;
