-- KATKOB 010 — taux de change par canal, tarification des cartes, KYC obligatoire, séquence des cartes,
-- recharge initiale automatique, Wallet <-> Carte. À exécuter UNE FOIS après 001-009 (idempotent autant que possible).

-- 0) Nouveaux types de comptes système: fx (position de change), card_funds (fonds des clients sur cartes)
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid='public.ledger_accounts'::regclass and contype='c'
           and pg_get_constraintdef(oid) like '%provider_settlement%' and pg_get_constraintdef(oid) like '%cashback_pool%' loop
    execute format('alter table public.ledger_accounts drop constraint %I', c);
  end loop;
end $$;
alter table ledger_accounts add constraint ledger_accounts_kind_check
  check (kind in ('user','business','reserve','fees','commissions','provider_settlement','pending','refunds','cashback_pool','fx','card_funds'));

-- 1) Taux de change HTG par 1 USD, indépendants par canal et par sens (versionnés)
create table if not exists fx_rates(
  id uuid primary key default gen_random_uuid(),
  channel text not null check (channel in ('moncash','natcash','plopplop')),
  direction text not null check (direction in ('deposit','withdrawal')),
  rate numeric(18,6) not null check (rate>0),   -- HTG pour 1 USD
  active boolean not null default true, version int not null default 1,
  reason text, created_by uuid, created_at timestamptz not null default now()
);
create or replace function get_fx(p_channel text,p_direction text) returns numeric language sql stable security definer set search_path=public as
$$ select rate from fx_rates where channel=p_channel and direction=p_direction and active order by version desc limit 1 $$;

alter table deposit_requests add column if not exists credit_currency text;
alter table deposit_requests add column if not exists fx_rate numeric(18,6);
alter table deposit_requests add column if not exists credit_amount numeric(20,2);
alter table withdrawal_requests add column if not exists source_currency text;
alter table withdrawal_requests add column if not exists fx_rate numeric(18,6);
alter table withdrawal_requests add column if not exists source_amount numeric(20,2);
alter table withdrawal_requests add column if not exists source_fee numeric(20,2);

-- Devis (dépôt: amount = montant payé; retrait: amount = montant versé au prestataire)
create or replace function quote_conversion(p_channel text,p_direction text,p_amount numeric,p_paid_cur text,p_wallet_cur text) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare v_fee numeric; v_rate numeric; v_wallet numeric; v_wfee numeric;
begin
  v_fee := quote_fee(p_direction,p_amount,p_paid_cur);
  if p_paid_cur=p_wallet_cur then
    if p_direction='deposit' then return jsonb_build_object('rate',null,'fee',v_fee,'wallet_amount',p_amount-v_fee,'wallet_currency',p_wallet_cur,'wallet_fee',v_fee,'total_wallet',p_amount-v_fee);
    else return jsonb_build_object('rate',null,'fee',v_fee,'wallet_amount',p_amount,'wallet_currency',p_wallet_cur,'wallet_fee',v_fee,'total_wallet',p_amount+v_fee); end if;
  end if;
  v_rate := get_fx(p_channel,p_direction);
  if v_rate is null then raise exception 'FX_RATE_MISSING'; end if;
  if p_direction='deposit' then
    v_wallet := case when p_paid_cur='HTG' then round((p_amount-v_fee)/v_rate,2) else round((p_amount-v_fee)*v_rate,2) end;
    return jsonb_build_object('rate',v_rate,'fee',v_fee,'wallet_amount',v_wallet,'wallet_currency',p_wallet_cur,'wallet_fee',v_fee,'total_wallet',v_wallet);
  end if;
  if p_paid_cur='HTG' then v_wallet := ceil(p_amount/v_rate*100)/100; v_wfee := ceil(v_fee/v_rate*100)/100;
  else v_wallet := ceil(p_amount*v_rate*100)/100; v_wfee := ceil(v_fee*v_rate*100)/100; end if;
  return jsonb_build_object('rate',v_rate,'fee',v_fee,'wallet_amount',v_wallet,'wallet_currency',p_wallet_cur,'wallet_fee',v_wfee,'total_wallet',v_wallet+v_wfee);
end $$;

-- Dépôt avec conversion éventuelle
drop function if exists request_deposit(text,numeric,text,text);
create or replace function request_deposit(p_provider text,p_amount numeric,p_currency text,p_phone text,p_target_currency text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_fee numeric; d deposit_requests; v_t text:=coalesce(p_target_currency,p_currency); v_q jsonb;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_provider not in ('moncash','natcash','plopplop') then raise exception 'PROVIDER_INVALID'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  if p_currency not in ('HTG','USD') or v_t not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  perform enforce_limits(uid,'deposit',p_amount,p_currency);
  v_q := quote_conversion(p_provider,'deposit',p_amount,p_currency,v_t);
  v_fee := (v_q->>'fee')::numeric;
  if (v_q->>'wallet_amount')::numeric<=0 then raise exception 'INVALID_AMOUNT'; end if;
  insert into deposit_requests(user_id,provider,amount,currency,fee,phone,reference,credit_currency,fx_rate,credit_amount)
    values(uid,p_provider,p_amount,p_currency,v_fee,p_phone,'DEP-'||upper(encode(gen_random_bytes(6),'hex')),v_t,(v_q->>'rate')::numeric,(v_q->>'wallet_amount')::numeric) returning * into d;
  return jsonb_build_object('id',d.id,'reference',d.reference,'fee',d.fee,'amount',d.amount,'currency',d.currency,'credit_amount',d.credit_amount,'credit_currency',d.credit_currency,'rate',d.fx_rate);
end $$;

create or replace function confirm_deposit(p_reference text,p_provider_ref text,p_paid numeric) returns uuid
language plpgsql security definer set search_path=public as $$
declare d deposit_requests; v_com numeric; v_tx uuid; v_cc text; v_leg uuid;
begin
  select * into d from deposit_requests where reference=p_reference for update;
  if not found then raise exception 'DEPOSIT_NOT_FOUND'; end if;
  if d.status='confirmee' then return d.ledger_tx_id; end if;
  if d.status in ('echouee','annulee') then raise exception 'DEPOSIT_CLOSED'; end if;
  if p_paid is not null and p_paid<>d.amount then raise exception 'AMOUNT_MISMATCH'; end if;
  v_cc := coalesce(d.credit_currency,d.currency);
  v_com := referral_total(d.user_id,d.fee);
  if v_cc=d.currency then
    v_tx := ledger_post('deposit',d.currency,d.amount,d.fee,d.user_id,null,'Dépôt '||d.provider,'dep:'||d.reference,jsonb_build_object('provider',d.provider,'provider_ref',p_provider_ref),
      jsonb_build_array(jsonb_build_object('account',sys_account('provider_settlement',d.currency),'direction','debit','amount',d.amount),
                        jsonb_build_object('account',user_acc(d.user_id,d.currency),'direction','credit','amount',d.amount-d.fee)) || fee_entries(d.fee,v_com,d.currency));
  else
    -- jambe 1 (devise payée): encaissement -> position de change ; jambe 2 (devise du portefeuille): position de change -> client
    v_leg := ledger_post('fx_leg',d.currency,d.amount,d.fee,d.user_id,null,'Encaissement '||d.provider,'depleg:'||d.reference,'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('provider_settlement',d.currency),'direction','debit','amount',d.amount),
                        jsonb_build_object('account',sys_account('fx',d.currency),'direction','credit','amount',d.amount-d.fee)) || fee_entries(d.fee,v_com,d.currency));
    v_tx := ledger_post('deposit',v_cc,d.credit_amount,0,d.user_id,null,'Dépôt '||d.provider||' ('||d.amount||' '||d.currency||' @ '||d.fx_rate||')','dep:'||d.reference,
      jsonb_build_object('provider',d.provider,'provider_ref',p_provider_ref,'paid_amount',d.amount,'paid_currency',d.currency,'fx_rate',d.fx_rate,'fee',d.fee,'leg',v_leg),
      jsonb_build_array(jsonb_build_object('account',sys_account('fx',v_cc),'direction','debit','amount',d.credit_amount),
                        jsonb_build_object('account',user_acc(d.user_id,v_cc),'direction','credit','amount',d.credit_amount)));
  end if;
  update deposit_requests set status='confirmee', provider_reference=coalesce(p_provider_ref,provider_reference), ledger_tx_id=v_tx, updated_at=now() where id=d.id;
  perform referral_record(coalesce(v_leg,v_tx),d.user_id,d.fee,d.currency);
  perform after_financial_tx(v_tx);
  perform notify(d.user_id,'deposit','Dépôt confirmé',coalesce(d.credit_amount,d.amount-d.fee)||' '||v_cc||' crédités');
  return v_tx;
end $$;

-- Retrait avec conversion éventuelle (p_amount = montant versé au prestataire en p_currency)
drop function if exists request_withdrawal(text,numeric,text,text);
create or replace function request_withdrawal(p_provider text,p_amount numeric,p_currency text,p_phone text,p_source_currency text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_src text:=coalesce(p_source_currency,p_currency); q jsonb; v_fee numeric; v_samt numeric; v_sfee numeric; v_rate numeric; acc uuid; v_avail numeric; w withdrawal_requests;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_provider not in ('moncash','natcash','plopplop') then raise exception 'PROVIDER_INVALID'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  if p_currency not in ('HTG','USD') or v_src not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  if coalesce(trim(p_phone),'')='' then raise exception 'PHONE_REQUIRED'; end if;
  if (select kyc_level from profiles where id=uid)<1 then raise exception 'KYC_REQUIRED'; end if;
  q := quote_conversion(p_provider,'withdrawal',p_amount,p_currency,v_src);
  v_fee := (q->>'fee')::numeric; v_samt := (q->>'wallet_amount')::numeric; v_sfee := (q->>'wallet_fee')::numeric; v_rate := (q->>'rate')::numeric;
  perform enforce_limits(uid,'withdrawal',v_samt,v_src);
  acc := user_acc(uid,v_src);
  perform 1 from ledger_accounts where id=acc for update;
  select balance-reserved into v_avail from ledger_accounts where id=acc;
  if v_avail<v_samt+v_sfee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  update ledger_accounts set reserved=reserved+v_samt+v_sfee where id=acc;
  insert into withdrawal_requests(user_id,provider,amount,currency,fee,phone,reference,source_currency,fx_rate,source_amount,source_fee)
    values(uid,p_provider,p_amount,p_currency,v_fee,p_phone,'WDR-'||upper(encode(gen_random_bytes(6),'hex')),v_src,v_rate,v_samt,v_sfee) returning * into w;
  insert into balance_reservations(account_id,amount,ref_type,ref_id) values(acc,v_samt+v_sfee,'withdrawal',w.id);
  return jsonb_build_object('id',w.id,'reference',w.reference,'fee',w.fee,'amount',w.amount,'currency',w.currency,'source_currency',v_src,'source_amount',v_samt,'source_fee',v_sfee,'rate',v_rate);
end $$;

create or replace function finalize_withdrawal(p_reference text,p_success boolean,p_provider_ref text,p_error text) returns uuid
language plpgsql security definer set search_path=public as $$
declare w withdrawal_requests; acc uuid; v_com numeric; v_tx uuid; v_src text; v_samt numeric; v_sfee numeric; v_leg uuid;
begin
  select * into w from withdrawal_requests where reference=p_reference for update;
  if not found then raise exception 'WITHDRAWAL_NOT_FOUND'; end if;
  if w.status='confirmee' then return w.ledger_tx_id; end if;
  if w.status in ('echouee','annulee') then return null; end if;
  v_src := coalesce(w.source_currency,w.currency); v_samt := coalesce(w.source_amount,w.amount); v_sfee := coalesce(w.source_fee,w.fee);
  acc := user_acc(w.user_id,v_src);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-(v_samt+v_sfee) where id=acc;
  update balance_reservations set status=case when p_success then 'consumed' else 'released' end where ref_type='withdrawal' and ref_id=w.id;
  if p_success then
    v_com := referral_total(w.user_id,v_sfee);
    if v_src=w.currency then
      v_tx := ledger_post('withdrawal',w.currency,w.amount,w.fee,w.user_id,null,'Retrait '||w.provider,'wdr:'||w.reference,jsonb_build_object('provider',w.provider,'provider_ref',p_provider_ref),
        jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',w.amount+w.fee),
                          jsonb_build_object('account',sys_account('provider_settlement',w.currency),'direction','credit','amount',w.amount)) || fee_entries(w.fee,v_com,w.currency));
    else
      v_tx := ledger_post('withdrawal',v_src,v_samt,v_sfee,w.user_id,null,'Retrait '||w.provider||' ('||w.amount||' '||w.currency||' @ '||w.fx_rate||')','wdr:'||w.reference,
        jsonb_build_object('provider',w.provider,'provider_ref',p_provider_ref,'payout_amount',w.amount,'payout_currency',w.currency,'fx_rate',w.fx_rate),
        jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',v_samt+v_sfee),
                          jsonb_build_object('account',sys_account('fx',v_src),'direction','credit','amount',v_samt)) || fee_entries(v_sfee,v_com,v_src));
      v_leg := ledger_post('fx_leg',w.currency,w.amount,0,w.user_id,null,'Décaissement '||w.provider,'wdrleg:'||w.reference,'{}'::jsonb,
        jsonb_build_array(jsonb_build_object('account',sys_account('fx',w.currency),'direction','debit','amount',w.amount),
                          jsonb_build_object('account',sys_account('provider_settlement',w.currency),'direction','credit','amount',w.amount)));
    end if;
    update withdrawal_requests set status='confirmee', provider_reference=p_provider_ref, ledger_tx_id=v_tx, updated_at=now() where id=w.id;
    perform referral_record(v_tx,w.user_id,v_sfee,v_src);
    perform after_financial_tx(v_tx);
    perform notify(w.user_id,'withdrawal','Retrait confirmé',w.amount||' '||w.currency||' envoyés');
    return v_tx;
  end if;
  update withdrawal_requests set status='echouee', error=p_error, updated_at=now() where id=w.id;
  perform notify(w.user_id,'withdrawal','Retrait échoué','Les fonds ont été libérés. '||coalesce(p_error,''));
  return null;
end $$;

-- 2) Cartes: colonnes, tarification versionnée, programme
alter table cards add column if not exists kind text not null default 'virtual';
alter table cards add column if not exists balance_confirmed numeric(20,2) not null default 0;
alter table cards add column if not exists balance_synced_at timestamptz;

create table if not exists card_pricing(
  id uuid primary key default gen_random_uuid(),
  kind text not null default 'virtual' check (kind in ('virtual','physical')),
  rank text not null check (rank in ('first','second','additional')),
  brand text check (brand in ('visa','mastercard')),            -- null = toutes marques
  currency text not null default 'USD' check (currency='USD'),
  creation_fee numeric(20,2) not null default 0 check (creation_fee>=0),
  initial_funding numeric(20,2) not null default 0 check (initial_funding>=0),
  funding_included boolean not null default false,               -- true: la recharge initiale est incluse dans creation_fee
  extra_fee numeric(20,2) not null default 0 check (extra_fee>=0),
  provider_cost numeric(20,2) not null default 0 check (provider_cost>=0),
  replacement_fee numeric(20,2) not null default 0, renewal_fee numeric(20,2) not null default 0, delivery_fee numeric(20,2) not null default 0,
  active boolean not null default true, version int not null default 1, reason text, created_by uuid, created_at timestamptz not null default now()
);
insert into card_pricing(kind,rank,creation_fee,initial_funding,reason)
select 'virtual',r,2,3,'Valeur de départ à configurer dans Admin › Cartes & Taux' from unnest(array['first','second','additional']) r
where not exists(select 1 from card_pricing);

insert into application_settings(key,value,description) values
 ('card_program','{"creation_enabled":true,"initial_funding_enabled":true,"max_cards_per_user":5}'::jsonb,'Programme cartes: activation, recharge initiale automatique, limite par utilisateur')
on conflict (key) do nothing;
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,reason)
select 'card_fund',null,0,0,0,'Frais de recharge de carte (à configurer)' where not exists(select 1 from fee_schedules where tx_type='card_fund');
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,reason)
select 'card_withdraw',null,0,0,0,'Frais de retrait de carte vers Wallet (à configurer)' where not exists(select 1 from fee_schedules where tx_type='card_withdraw');

create table if not exists card_issuance_requests(
  id uuid primary key default gen_random_uuid(),
  reference text not null unique default ('CIR-'||upper(encode(gen_random_bytes(6),'hex'))),
  idempotency_key text unique,
  user_id uuid not null references profiles(id),
  brand text not null check (brand in ('visa','mastercard')), kind text not null default 'virtual', ordinal int not null, rank text not null, currency text not null default 'USD',
  creation_fee numeric(20,2) not null, extra_fee numeric(20,2) not null, initial_funding numeric(20,2) not null, funding_included boolean not null,
  revenue_amount numeric(20,2) not null, total_amount numeric(20,2) not null, provider_cost numeric(20,2) not null default 0,
  status text not null default 'paiement_reserve' check (status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financee','financement_echoue','financement_annule','creation_echouee','annulee')),
  card_id uuid references cards(id), provider_ref text, error text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists ix_cir_user on card_issuance_requests(user_id,created_at desc);
create table if not exists card_issuance_payments(
  id uuid primary key default gen_random_uuid(), request_id uuid not null references card_issuance_requests(id), kind text not null check (kind in ('creation_fee','initial_funding','release')),
  amount numeric(20,2) not null, ledger_tx_id uuid, created_at timestamptz default now()
);
create table if not exists card_initial_funding_transactions(
  id uuid primary key default gen_random_uuid(), request_id uuid not null unique references card_issuance_requests(id), card_id uuid references cards(id),
  amount numeric(20,2) not null, provider_ref text, status text not null default 'confirmee', created_at timestamptz default now()
);
create table if not exists provider_events(
  id bigserial primary key, provider text not null, event_type text, reference text, payload jsonb, created_at timestamptz default now()
);
create table if not exists card_transfers(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), card_id uuid not null references cards(id),
  direction text not null check (direction in ('fund','withdraw')), amount numeric(20,2) not null check (amount>0), currency text not null, fee numeric(20,2) not null default 0,
  reference text not null unique default ('CTR-'||upper(encode(gen_random_bytes(6),'hex'))), idempotency_key text unique,
  status text not null default 'en_attente' check (status in ('en_attente','en_traitement','confirmee','echouee')),
  provider_ref text, ledger_tx_id uuid, error text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists ix_ctr_user on card_transfers(user_id,created_at desc);

create or replace function card_program() returns jsonb language sql stable security definer set search_path=public as
$$ select coalesce((select value from application_settings where key='card_program'),'{"creation_enabled":true,"initial_funding_enabled":true,"max_cards_per_user":5}'::jsonb) $$;

-- 3) Devis d'émission: éligibilité (KYC approuvé), séquence, tarif, solde
create or replace function issuance_quote(p_brand text,p_kind text default 'virtual') returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pf profiles; prog jsonb; n_created int; ordn int; rk text; pr card_pricing; v_fund numeric; v_rev numeric; v_total numeric; v_avail numeric; reasons text[]:='{}'; v_pending text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_brand not in ('visa','mastercard') or p_kind not in ('virtual','physical') then raise exception 'INVALID_CARD_TYPE'; end if;
  select * into pf from profiles where id=uid; prog := card_program();
  if pf.status<>'active' then reasons := reasons || 'ACCOUNT_RESTRICTED'; end if;
  if pf.kyc_status<>'verifie' or pf.kyc_level<1 then reasons := reasons || 'KYC_REQUIRED'; end if;
  if coalesce((prog->>'creation_enabled')::boolean,true) is not true then reasons := reasons || 'CREATION_DISABLED'; end if;
  select count(*) into n_created from cards where user_id=uid and kind=p_kind and status not in ('demandee','refusee');
  if (select count(*) from cards where user_id=uid and status not in ('demandee','refusee'))>=coalesce((prog->>'max_cards_per_user')::int,5) then reasons := reasons || 'CARD_LIMIT_REACHED'; end if;
  select status into v_pending from card_issuance_requests where user_id=uid and status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financement_echoue') order by created_at desc limit 1;
  if v_pending is not null then reasons := reasons || 'REQUEST_IN_PROGRESS'; end if;
  ordn := n_created+1; rk := case ordn when 1 then 'first' when 2 then 'second' else 'additional' end;
  select * into pr from card_pricing where kind=p_kind and rank=rk and active and (brand=p_brand or brand is null) order by (brand is not null) desc, version desc limit 1;
  if not found then reasons := reasons || 'NO_PRICING'; end if;
  select a.balance-a.reserved into v_avail from ledger_accounts a where a.id=user_acc(uid,'USD');
  v_fund := case when pr.id is not null and coalesce((prog->>'initial_funding_enabled')::boolean,true) then pr.initial_funding else 0 end;
  v_rev := case when pr.id is null then 0 else greatest(pr.creation_fee+pr.extra_fee-case when pr.funding_included then v_fund else 0 end,0) end;
  v_total := v_rev+v_fund;
  if pr.id is not null and coalesce(v_avail,0)<v_total then reasons := reasons || 'INSUFFICIENT_FUNDS'; end if;
  return jsonb_build_object('eligible',coalesce(array_length(reasons,1),0)=0,'reasons',to_jsonb(reasons),'ordinal',ordn,'rank',rk,'brand',p_brand,'kind',p_kind,'currency','USD',
    'creation_fee',coalesce(pr.creation_fee,0),'extra_fee',coalesce(pr.extra_fee,0),'initial_funding',v_fund,'funding_included',coalesce(pr.funding_included,false),
    'revenue',v_rev,'total',v_total,'card_credit',v_fund,'wallet_balance',coalesce(v_avail,0),'wallet_after',coalesce(v_avail,0)-v_total,'missing',greatest(v_total-coalesce(v_avail,0),0),
    'pending_status',v_pending,'kyc_status',pf.kyc_status);
end $$;

create or replace function request_card_issuance(p_brand text,p_kind text,p_idem text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); q jsonb; acc uuid; v_key text; r card_issuance_requests; pr card_pricing; rsn text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(p_idem,'')='' then raise exception 'IDEMPOTENCY_REQUIRED'; end if;
  v_key := uid::text||':'||p_idem;
  select * into r from card_issuance_requests where idempotency_key=v_key;
  if found then return jsonb_build_object('id',r.id,'reference',r.reference,'status',r.status,'total',r.total_amount,'initial_funding',r.initial_funding,'brand',r.brand,'replayed',true); end if;
  perform 1 from profiles where id=uid for update;           -- sérialise les demandes d'un même utilisateur
  q := issuance_quote(p_brand,p_kind);
  if (q->>'eligible')::boolean is not true then
    rsn := q->'reasons'->>0;
    raise exception '%', rsn;
  end if;
  acc := user_acc(uid,'USD');
  perform 1 from ledger_accounts where id=acc for update;
  if (select balance-reserved from ledger_accounts where id=acc) < (q->>'total')::numeric then raise exception 'INSUFFICIENT_FUNDS'; end if;
  select * into pr from card_pricing where kind=p_kind and rank=q->>'rank' and active and (brand=p_brand or brand is null) order by (brand is not null) desc, version desc limit 1;
  update ledger_accounts set reserved=reserved+(q->>'total')::numeric where id=acc;
  insert into card_issuance_requests(idempotency_key,user_id,brand,kind,ordinal,rank,creation_fee,extra_fee,initial_funding,funding_included,revenue_amount,total_amount,provider_cost)
    values(v_key,uid,p_brand,p_kind,(q->>'ordinal')::int,q->>'rank',pr.creation_fee,pr.extra_fee,(q->>'initial_funding')::numeric,pr.funding_included,(q->>'revenue')::numeric,(q->>'total')::numeric,pr.provider_cost) returning * into r;
  insert into balance_reservations(account_id,amount,ref_type,ref_id) values(acc,r.total_amount,'card_issuance',r.id);
  return jsonb_build_object('id',r.id,'reference',r.reference,'status',r.status,'total',r.total_amount,'initial_funding',r.initial_funding,'brand',r.brand,'replayed',false);
end $$;

-- Étapes serveur (service_role uniquement, appelées par l'Edge Function card-action)
create or replace function issuance_mark(p_ref text,p_status text,p_provider_ref text,p_error text) returns void language sql security definer set search_path=public as
$$ update card_issuance_requests set status=p_status, provider_ref=coalesce(p_provider_ref,provider_ref), error=p_error, updated_at=now()
   where reference=p_ref and status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financement_echoue') $$;

create or replace function issuance_creation_failed(p_ref text,p_error text) returns void language plpgsql security definer set search_path=public as $$
declare r card_issuance_requests; acc uuid;
begin
  select * into r from card_issuance_requests where reference=p_ref for update;
  if not found or r.status not in ('paiement_reserve','creation_en_cours') then return; end if;
  acc := user_acc(r.user_id,r.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-r.total_amount where id=acc;
  update balance_reservations set status='released' where ref_type='card_issuance' and ref_id=r.id;
  update card_issuance_requests set status='creation_echouee', error=p_error, updated_at=now() where id=r.id;
  perform notify(r.user_id,'card','Création de carte échouée','Aucun frais n''a été prélevé. '||coalesce(p_error,''));
end $$;

create or replace function issuance_card_created(p_ref text,p_card uuid,p_provider_ref text) returns void language plpgsql security definer set search_path=public as $$
declare r card_issuance_requests; acc uuid; v_tx uuid;
begin
  select * into r from card_issuance_requests where reference=p_ref for update;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  if r.status not in ('paiement_reserve','creation_en_cours') then return; end if;   -- idempotent
  acc := user_acc(r.user_id,r.currency);
  perform 1 from ledger_accounts where id=acc for update;
  if r.revenue_amount>0 then
    update ledger_accounts set reserved=reserved-r.revenue_amount where id=acc;
    v_tx := ledger_post('card_creation_fee',r.currency,r.revenue_amount,r.revenue_amount,r.user_id,null,'Création carte '||upper(r.brand),'cir:fee:'||r.reference,jsonb_build_object('request',r.reference),
      jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',r.revenue_amount),jsonb_build_object('account',sys_account('fees',r.currency),'direction','credit','amount',r.revenue_amount)));
    insert into card_issuance_payments(request_id,kind,amount,ledger_tx_id) values(r.id,'creation_fee',r.revenue_amount,v_tx);
  end if;
  update cards set kind=r.kind where id=p_card;
  update card_issuance_requests set card_id=p_card, provider_ref=coalesce(p_provider_ref,provider_ref), status=case when r.initial_funding>0 then 'creee' else 'financee' end, updated_at=now() where id=r.id;
  if r.initial_funding<=0 then update balance_reservations set status='consumed' where ref_type='card_issuance' and ref_id=r.id; end if;
  perform notify(r.user_id,'card','Carte créée',case when r.initial_funding>0 then 'Financement initial en cours de confirmation.' else 'Votre carte est prête.' end);
end $$;

create or replace function issuance_funding_confirmed(p_ref text,p_provider_ref text) returns void language plpgsql security definer set search_path=public as $$
declare r card_issuance_requests; acc uuid; v_tx uuid;
begin
  select * into r from card_issuance_requests where reference=p_ref for update;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  if r.status='financee' then return; end if;
  if r.status not in ('creee','financement_en_cours','financement_echoue') then raise exception 'REQUEST_STATE'; end if;
  acc := user_acc(r.user_id,r.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-r.initial_funding where id=acc;
  v_tx := ledger_post('card_load',r.currency,r.initial_funding,0,r.user_id,null,'Recharge initiale carte','cir:fund:'||r.reference,jsonb_build_object('request',r.reference,'card',r.card_id),
    jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',r.initial_funding),jsonb_build_object('account',sys_account('card_funds',r.currency),'direction','credit','amount',r.initial_funding)));
  insert into card_issuance_payments(request_id,kind,amount,ledger_tx_id) values(r.id,'initial_funding',r.initial_funding,v_tx);
  insert into card_initial_funding_transactions(request_id,card_id,amount,provider_ref) values(r.id,r.card_id,r.initial_funding,p_provider_ref) on conflict do nothing;
  update cards set balance_confirmed=balance_confirmed+r.initial_funding, balance_synced_at=now() where id=r.card_id;
  update balance_reservations set status='consumed' where ref_type='card_issuance' and ref_id=r.id;
  update card_issuance_requests set status='financee', updated_at=now() where id=r.id;
  perform notify(r.user_id,'card','Carte prête',r.initial_funding||' '||r.currency||' confirmés sur votre carte.');
end $$;

create or replace function admin_release_issuance_funding(p_ref text,p_reason text) returns void language plpgsql security definer set search_path=public as $$
declare r card_issuance_requests; acc uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select * into r from card_issuance_requests where reference=p_ref for update;
  if not found or r.status<>'financement_echoue' then raise exception 'REQUEST_STATE'; end if;
  acc := user_acc(r.user_id,r.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-r.initial_funding where id=acc;
  update balance_reservations set status='released' where ref_type='card_issuance' and ref_id=r.id;
  insert into card_issuance_payments(request_id,kind,amount) values(r.id,'release',r.initial_funding);
  update card_issuance_requests set status='financement_annule', updated_at=now() where id=r.id;
  perform notify(r.user_id,'card','Financement initial annulé','Les fonds réservés ont été libérés dans votre portefeuille.');
  perform audit('release_issuance_funding','card_issuance_requests',p_ref,p_reason);
end $$;

-- 4) Wallet <-> Carte
create or replace function request_card_fund(p_card uuid,p_amount numeric,p_idem text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); c cards; v_fee numeric; acc uuid; v_key text; t card_transfers;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if (select kyc_status from profiles where id=uid)<>'verifie' then raise exception 'KYC_REQUIRED'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  v_key := uid::text||':'||coalesce(p_idem,'');
  select * into t from card_transfers where idempotency_key=v_key; if found then return jsonb_build_object('reference',t.reference,'status',t.status,'replayed',true); end if;
  select * into c from cards where id=p_card and user_id=uid; if not found or c.status<>'active' then raise exception 'CARD_NOT_ACTIVE'; end if;
  v_fee := quote_fee('card_fund',p_amount,c.currency);
  acc := user_acc(uid,c.currency);
  perform 1 from ledger_accounts where id=acc for update;
  if (select balance-reserved from ledger_accounts where id=acc)<p_amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  update ledger_accounts set reserved=reserved+p_amount+v_fee where id=acc;
  insert into card_transfers(user_id,card_id,direction,amount,currency,fee,idempotency_key) values(uid,p_card,'fund',p_amount,c.currency,v_fee,v_key) returning * into t;
  insert into balance_reservations(account_id,amount,ref_type,ref_id) values(acc,p_amount+v_fee,'card_fund',t.id);
  return jsonb_build_object('reference',t.reference,'status',t.status,'fee',v_fee,'amount',p_amount,'currency',c.currency,'replayed',false);
end $$;

create or replace function finalize_card_fund(p_ref text,p_success boolean,p_provider_ref text,p_error text) returns uuid
language plpgsql security definer set search_path=public as $$
declare t card_transfers; acc uuid; v_com numeric; v_tx uuid;
begin
  select * into t from card_transfers where reference=p_ref and direction='fund' for update;
  if not found then raise exception 'TRANSFER_NOT_FOUND'; end if;
  if t.status='confirmee' then return t.ledger_tx_id; end if;
  if t.status='echouee' then return null; end if;
  acc := user_acc(t.user_id,t.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-(t.amount+t.fee) where id=acc;
  update balance_reservations set status=case when p_success then 'consumed' else 'released' end where ref_type='card_fund' and ref_id=t.id;
  if not p_success then
    update card_transfers set status='echouee', error=p_error, updated_at=now() where id=t.id;
    perform notify(t.user_id,'card','Recharge de carte échouée','Les fonds ont été libérés. '||coalesce(p_error,''));
    return null;
  end if;
  v_com := referral_total(t.user_id,t.fee);
  v_tx := ledger_post('card_load',t.currency,t.amount,t.fee,t.user_id,null,'Recharge de carte','ctr:'||t.reference,jsonb_build_object('card',t.card_id,'provider_ref',p_provider_ref),
    jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',t.amount+t.fee),jsonb_build_object('account',sys_account('card_funds',t.currency),'direction','credit','amount',t.amount)) || fee_entries(t.fee,v_com,t.currency));
  update cards set balance_confirmed=balance_confirmed+t.amount, balance_synced_at=now() where id=t.card_id;
  update card_transfers set status='confirmee', provider_ref=p_provider_ref, ledger_tx_id=v_tx, updated_at=now() where id=t.id;
  perform referral_record(v_tx,t.user_id,t.fee,t.currency);
  perform notify(t.user_id,'card','Carte rechargée',t.amount||' '||t.currency||' confirmés sur la carte.');
  return v_tx;
end $$;

create or replace function request_card_withdraw(p_card uuid,p_amount numeric,p_idem text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); c cards; v_fee numeric; v_key text; t card_transfers; v_pending numeric;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  v_key := uid::text||':'||coalesce(p_idem,'');
  select * into t from card_transfers where idempotency_key=v_key; if found then return jsonb_build_object('reference',t.reference,'status',t.status,'replayed',true); end if;
  select * into c from cards where id=p_card and user_id=uid for update; if not found or c.status not in ('active','suspendue') then raise exception 'CARD_NOT_ACTIVE'; end if;
  select coalesce(sum(amount),0) into v_pending from card_transfers where card_id=p_card and direction='withdraw' and status in ('en_attente','en_traitement');
  if c.balance_confirmed-v_pending<p_amount then raise exception 'INSUFFICIENT_CARD_BALANCE'; end if;
  v_fee := quote_fee('card_withdraw',p_amount,c.currency);
  if v_fee>=p_amount then raise exception 'INVALID_AMOUNT'; end if;
  insert into card_transfers(user_id,card_id,direction,amount,currency,fee,idempotency_key) values(uid,p_card,'withdraw',p_amount,c.currency,v_fee,v_key) returning * into t;
  return jsonb_build_object('reference',t.reference,'status',t.status,'fee',v_fee,'amount',p_amount,'currency',c.currency,'replayed',false);
end $$;

create or replace function finalize_card_withdraw(p_ref text,p_success boolean,p_provider_ref text,p_error text) returns uuid
language plpgsql security definer set search_path=public as $$
declare t card_transfers; v_com numeric; v_tx uuid;
begin
  select * into t from card_transfers where reference=p_ref and direction='withdraw' for update;
  if not found then raise exception 'TRANSFER_NOT_FOUND'; end if;
  if t.status='confirmee' then return t.ledger_tx_id; end if;
  if t.status='echouee' then return null; end if;
  if not p_success then update card_transfers set status='echouee', error=p_error, updated_at=now() where id=t.id; return null; end if;
  v_com := referral_total(t.user_id,t.fee);
  v_tx := ledger_post('card_unload',t.currency,t.amount,t.fee,t.user_id,null,'Retrait de carte vers portefeuille','ctr:'||t.reference,jsonb_build_object('card',t.card_id,'provider_ref',p_provider_ref),
    jsonb_build_array(jsonb_build_object('account',sys_account('card_funds',t.currency),'direction','debit','amount',t.amount),jsonb_build_object('account',user_acc(t.user_id,t.currency),'direction','credit','amount',t.amount-t.fee)) || fee_entries(t.fee,v_com,t.currency));
  update cards set balance_confirmed=greatest(balance_confirmed-t.amount,0), balance_synced_at=now() where id=t.card_id;
  update card_transfers set status='confirmee', provider_ref=p_provider_ref, ledger_tx_id=v_tx, updated_at=now() where id=t.id;
  perform referral_record(v_tx,t.user_id,t.fee,t.currency);
  perform notify(t.user_id,'card','Retrait de carte confirmé',(t.amount-t.fee)||' '||t.currency||' crédités dans votre portefeuille.');
  return v_tx;
end $$;

create or replace function card_record_spend(p_card uuid,p_ext_ref text,p_amount numeric,p_currency text) returns uuid
language plpgsql security definer set search_path=public as $$
declare c cards;
begin
  select * into c from cards where id=p_card for update;
  if not found then raise exception 'CARD_NOT_FOUND'; end if;
  update cards set balance_confirmed=greatest(balance_confirmed-p_amount,0), balance_synced_at=now() where id=p_card;
  return ledger_post('card_spend',p_currency,p_amount,0,c.user_id,null,'Dépense carte','cardspend:'||p_ext_ref,jsonb_build_object('card',p_card),
    jsonb_build_array(jsonb_build_object('account',sys_account('card_funds',p_currency),'direction','debit','amount',p_amount),jsonb_build_object('account',sys_account('provider_settlement',p_currency),'direction','credit','amount',p_amount)));
end $$;
create or replace function card_set_balance(p_card uuid,p_balance numeric) returns void language sql security definer set search_path=public as
$$ update cards set balance_confirmed=p_balance, balance_synced_at=now() where id=p_card $$;

-- 5) Administration
create or replace function admin_set_card_pricing(p_kind text,p_rank text,p_brand text,p_creation_fee numeric,p_initial_funding numeric,p_funding_included boolean,p_extra_fee numeric,p_provider_cost numeric,p_reason text) returns void
language plpgsql security definer set search_path=public as $$
declare v int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  if p_funding_included and p_creation_fee+p_extra_fee<p_initial_funding then raise exception 'FUNDING_EXCEEDS_PRICE'; end if;
  select coalesce(max(version),0)+1 into v from card_pricing where kind=p_kind and rank=p_rank and brand is not distinct from p_brand;
  update card_pricing set active=false where kind=p_kind and rank=p_rank and brand is not distinct from p_brand and active;
  insert into card_pricing(kind,rank,brand,creation_fee,initial_funding,funding_included,extra_fee,provider_cost,version,reason,created_by)
    values(p_kind,p_rank,p_brand,p_creation_fee,p_initial_funding,p_funding_included,p_extra_fee,p_provider_cost,v,p_reason,auth.uid());
  perform audit('card_pricing','card_pricing',p_kind||':'||p_rank||':'||coalesce(p_brand,'*'),p_reason,jsonb_build_object('creation',p_creation_fee,'funding',p_initial_funding,'included',p_funding_included,'version',v));
end $$;
create or replace function admin_set_card_program(p_value jsonb,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  insert into application_settings(key,value) values('card_program',p_value) on conflict(key) do update set value=excluded.value, updated_at=now();
  perform audit('card_program','application_settings','card_program',p_reason,p_value);
end $$;
create or replace function admin_set_fx_rate(p_channel text,p_direction text,p_rate numeric,p_reason text) returns void language plpgsql security definer set search_path=public as $$
declare v int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select coalesce(max(version),0)+1 into v from fx_rates where channel=p_channel and direction=p_direction;
  update fx_rates set active=false where channel=p_channel and direction=p_direction and active;
  insert into fx_rates(channel,direction,rate,version,reason,created_by) values(p_channel,p_direction,p_rate,v,p_reason,auth.uid());
  perform audit('fx_rate','fx_rates',p_channel||':'||p_direction,p_reason,jsonb_build_object('rate',p_rate,'version',v));
end $$;

-- 6) RLS + privilèges des nouvelles tables
do $$ declare t text; begin
  foreach t in array array['fx_rates','card_pricing','card_issuance_requests','card_issuance_payments','card_initial_funding_transactions','provider_events','card_transfers'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists admin_select on public.%I', t);
    execute format('create policy admin_select on public.%I for select to authenticated using (is_admin())', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert,update,delete,truncate on public.%I from authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
drop policy if exists read_active on fx_rates;      create policy read_active on fx_rates for select to authenticated using (active);
drop policy if exists read_active on card_pricing;  create policy read_active on card_pricing for select to authenticated using (active);
drop policy if exists own_select on card_issuance_requests; create policy own_select on card_issuance_requests for select to authenticated using (user_id=auth.uid());
drop policy if exists own_select on card_transfers;         create policy own_select on card_transfers for select to authenticated using (user_id=auth.uid());
drop policy if exists own_select on card_issuance_payments; create policy own_select on card_issuance_payments for select to authenticated using (request_id in (select id from card_issuance_requests));
drop policy if exists own_select on card_initial_funding_transactions; create policy own_select on card_initial_funding_transactions for select to authenticated using (request_id in (select id from card_issuance_requests));

-- 7) Privilèges des fonctions
do $$ declare f record; svc text[] := array['get_fx','issuance_mark','issuance_creation_failed','issuance_card_created','issuance_funding_confirmed','finalize_card_fund','finalize_card_withdraw','card_record_spend','card_set_balance','card_program','confirm_deposit','finalize_withdrawal'];
  usr text[] := array['quote_conversion','request_deposit','request_withdrawal','issuance_quote','request_card_issuance','request_card_fund','request_card_withdraw','admin_release_issuance_funding','admin_set_card_pricing','admin_set_card_program','admin_set_fx_rate'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(svc||usr) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
-- card_program() doit rester lisible pour l'application
grant execute on function card_program() to authenticated;

-- 8) Contrôle
select ledger_integrity_check();
