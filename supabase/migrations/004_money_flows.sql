-- KATKOB 004 — dépôts, retraits, transferts, paiements, split, services, remboursements
create table if not exists payment_providers(
  provider text primary key, label text, state text not null default 'configuration_requise', last_sync timestamptz, last_error text
);
insert into payment_providers(provider,label) values('moncash','MonCash (Digicel)'),('natcash','NatCash (Natcom)'),('plopplop','Pay''m Plop Plop'),('card_issuer','Émetteur de cartes'),('kyc','Fournisseur KYC'),('services','Recharges et factures') on conflict do nothing;

create table if not exists provider_transactions(
  id uuid primary key default gen_random_uuid(), provider text not null, direction text, reference text, payload jsonb, status text, created_at timestamptz default now()
);
create table if not exists provider_webhooks(
  id uuid primary key default gen_random_uuid(), provider text not null, event_id text not null, signature_valid boolean not null,
  payload jsonb, processed boolean not null default false, received_at timestamptz not null default now(), unique(provider,event_id)
);
create table if not exists mobile_money_accounts(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, provider text not null, phone text not null, created_at timestamptz default now(), unique(user_id,provider,phone)
);

create table if not exists deposit_requests(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  provider text not null check (provider in ('moncash','natcash','plopplop')),
  amount numeric(20,2) not null check (amount>0), currency text not null, fee numeric(20,2) not null default 0,
  phone text, reference text not null unique, provider_reference text, payment_url text,
  status text not null default 'initiee' check (status in ('initiee','en_attente','en_traitement','confirmee','echouee','annulee')),
  ledger_tx_id uuid, error text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists withdrawal_requests(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  provider text not null check (provider in ('moncash','natcash','plopplop')),
  amount numeric(20,2) not null check (amount>0), currency text not null, fee numeric(20,2) not null default 0,
  phone text not null, reference text not null unique, provider_reference text,
  status text not null default 'en_attente' check (status in ('initiee','en_attente','en_traitement','confirmee','echouee','annulee')),
  ledger_tx_id uuid, error text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists balance_reservations(
  id uuid primary key default gen_random_uuid(), account_id uuid not null references ledger_accounts(id), amount numeric(20,4) not null,
  ref_type text not null, ref_id uuid not null, status text not null default 'active' check (status in ('active','released','consumed')), created_at timestamptz default now()
);
create index if not exists ix_dep_user on deposit_requests(user_id,created_at desc);
create index if not exists ix_wd_user on withdrawal_requests(user_id,created_at desc);

create or replace view wallet_balances with (security_invoker=true) as
select w.id as wallet_id, w.user_id, w.currency, a.balance, a.reserved, (a.balance-a.reserved) as available,
  coalesce((select sum(d.amount-d.fee) from deposit_requests d where d.user_id=w.user_id and d.currency=w.currency and d.status in ('initiee','en_attente','en_traitement')),0) as pending_in
from wallets w join ledger_accounts a on a.id=w.account_id;

-- ===== Transferts KATKOB -> KATKOB =====
create or replace function transfer_funds(p_recipient text,p_amount numeric,p_currency text,p_note text default null,p_idem text default null) returns uuid
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); rid uuid; v_fee numeric; sacc uuid; racc uuid; v_com numeric; v_tx uuid; v_avail numeric; v_key text; v_rec text:=lower(trim(p_recipient));
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  if p_currency not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  v_key := case when p_idem is null then null else uid::text||':'||p_idem end;
  if v_key is not null then select id into v_tx from ledger_transactions where idempotency_key=v_key; if found then return v_tx; end if; end if;
  select id into rid from profiles where status='active' and (lower(email)=v_rec or phone=trim(p_recipient) or lower(username)=v_rec or id::text=v_rec) limit 1;
  if rid is null then raise exception 'RECIPIENT_NOT_FOUND'; end if;
  if rid=uid then raise exception 'SELF_TRANSFER'; end if;
  perform enforce_limits(uid,'transfer',p_amount,p_currency);
  v_fee := quote_fee('transfer',p_amount,p_currency);
  sacc := user_acc(uid,p_currency); racc := user_acc(rid,p_currency);
  perform 1 from ledger_accounts where id in (sacc,racc) order by id for update;
  select balance-reserved into v_avail from ledger_accounts where id=sacc;
  if v_avail < p_amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  v_com := referral_total(uid,v_fee);
  v_tx := ledger_post('transfer',p_currency,p_amount,v_fee,uid,rid,p_note,v_key,'{}'::jsonb,
    jsonb_build_array(jsonb_build_object('account',sacc,'direction','debit','amount',p_amount+v_fee),
                      jsonb_build_object('account',racc,'direction','credit','amount',p_amount)) || fee_entries(v_fee,v_com,p_currency));
  perform referral_record(v_tx,uid,v_fee,p_currency);
  perform after_financial_tx(v_tx);
  perform notify(rid,'transfer','Argent reçu','Vous avez reçu '||p_amount||' '||p_currency);
  perform notify(uid,'transfer','Transfert confirmé','Envoyé: '||p_amount||' '||p_currency);
  return v_tx;
end $$;

-- ===== Dépôts =====
create or replace function request_deposit(p_provider text,p_amount numeric,p_currency text,p_phone text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_fee numeric; d deposit_requests;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_provider not in ('moncash','natcash','plopplop') then raise exception 'PROVIDER_INVALID'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  perform enforce_limits(uid,'deposit',p_amount,p_currency);
  v_fee := quote_fee('deposit',p_amount,p_currency);
  insert into deposit_requests(user_id,provider,amount,currency,fee,phone,reference)
    values(uid,p_provider,p_amount,p_currency,v_fee,p_phone,'DEP-'||upper(encode(gen_random_bytes(6),'hex'))) returning * into d;
  return jsonb_build_object('id',d.id,'reference',d.reference,'fee',d.fee,'amount',d.amount,'currency',d.currency);
end $$;

create or replace function mark_deposit(p_reference text,p_status text,p_provider_ref text,p_url text,p_error text) returns void
language plpgsql security definer set search_path=public as $$
begin
  update deposit_requests set status=p_status, provider_reference=coalesce(p_provider_ref,provider_reference), payment_url=coalesce(p_url,payment_url), error=p_error, updated_at=now()
   where reference=p_reference and status not in ('confirmee','echouee','annulee');
end $$;

create or replace function confirm_deposit(p_reference text,p_provider_ref text,p_paid numeric) returns uuid
language plpgsql security definer set search_path=public as $$
declare d deposit_requests; v_com numeric; v_tx uuid; uacc uuid;
begin
  select * into d from deposit_requests where reference=p_reference for update;
  if not found then raise exception 'DEPOSIT_NOT_FOUND'; end if;
  if d.status='confirmee' then return d.ledger_tx_id; end if;
  if d.status in ('echouee','annulee') then raise exception 'DEPOSIT_CLOSED'; end if;
  if p_paid is not null and p_paid<>d.amount then raise exception 'AMOUNT_MISMATCH'; end if;
  uacc := user_acc(d.user_id,d.currency);
  v_com := referral_total(d.user_id,d.fee);
  v_tx := ledger_post('deposit',d.currency,d.amount,d.fee,d.user_id,null,'Dépôt '||d.provider,'dep:'||d.reference,jsonb_build_object('provider',d.provider,'provider_ref',p_provider_ref),
    jsonb_build_array(jsonb_build_object('account',sys_account('provider_settlement',d.currency),'direction','debit','amount',d.amount),
                      jsonb_build_object('account',uacc,'direction','credit','amount',d.amount-d.fee)) || fee_entries(d.fee,v_com,d.currency));
  update deposit_requests set status='confirmee', provider_reference=coalesce(p_provider_ref,provider_reference), ledger_tx_id=v_tx, updated_at=now() where id=d.id;
  perform referral_record(v_tx,d.user_id,d.fee,d.currency);
  perform after_financial_tx(v_tx);
  perform notify(d.user_id,'deposit','Dépôt confirmé',d.amount||' '||d.currency||' crédités');
  return v_tx;
end $$;

-- ===== Retraits =====
create or replace function request_withdrawal(p_provider text,p_amount numeric,p_currency text,p_phone text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_fee numeric; acc uuid; v_avail numeric; w withdrawal_requests;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_provider not in ('moncash','natcash','plopplop') then raise exception 'PROVIDER_INVALID'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  if coalesce(trim(p_phone),'')='' then raise exception 'PHONE_REQUIRED'; end if;
  if (select kyc_level from profiles where id=uid)<1 then raise exception 'KYC_REQUIRED'; end if;
  perform enforce_limits(uid,'withdrawal',p_amount,p_currency);
  v_fee := quote_fee('withdrawal',p_amount,p_currency);
  acc := user_acc(uid,p_currency);
  perform 1 from ledger_accounts where id=acc for update;
  select balance-reserved into v_avail from ledger_accounts where id=acc;
  if v_avail<p_amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  update ledger_accounts set reserved=reserved+p_amount+v_fee where id=acc;
  insert into withdrawal_requests(user_id,provider,amount,currency,fee,phone,reference)
    values(uid,p_provider,p_amount,p_currency,v_fee,p_phone,'WDR-'||upper(encode(gen_random_bytes(6),'hex'))) returning * into w;
  insert into balance_reservations(account_id,amount,ref_type,ref_id) values(acc,p_amount+v_fee,'withdrawal',w.id);
  return jsonb_build_object('id',w.id,'reference',w.reference,'fee',w.fee,'amount',w.amount,'currency',w.currency);
end $$;

create or replace function finalize_withdrawal(p_reference text,p_success boolean,p_provider_ref text,p_error text) returns uuid
language plpgsql security definer set search_path=public as $$
declare w withdrawal_requests; acc uuid; v_com numeric; v_tx uuid;
begin
  select * into w from withdrawal_requests where reference=p_reference for update;
  if not found then raise exception 'WITHDRAWAL_NOT_FOUND'; end if;
  if w.status in ('confirmee') then return w.ledger_tx_id; end if;
  if w.status in ('echouee','annulee') then return null; end if;
  acc := user_acc(w.user_id,w.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-(w.amount+w.fee) where id=acc;
  update balance_reservations set status=case when p_success then 'consumed' else 'released' end where ref_type='withdrawal' and ref_id=w.id;
  if p_success then
    v_com := referral_total(w.user_id,w.fee);
    v_tx := ledger_post('withdrawal',w.currency,w.amount,w.fee,w.user_id,null,'Retrait '||w.provider,'wdr:'||w.reference,jsonb_build_object('provider',w.provider,'provider_ref',p_provider_ref),
      jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',w.amount+w.fee),
                        jsonb_build_object('account',sys_account('provider_settlement',w.currency),'direction','credit','amount',w.amount)) || fee_entries(w.fee,v_com,w.currency));
    update withdrawal_requests set status='confirmee', provider_reference=p_provider_ref, ledger_tx_id=v_tx, updated_at=now() where id=w.id;
    perform referral_record(v_tx,w.user_id,w.fee,w.currency);
    perform after_financial_tx(v_tx);
    perform notify(w.user_id,'withdrawal','Retrait confirmé',w.amount||' '||w.currency||' envoyés');
    return v_tx;
  else
    update withdrawal_requests set status='echouee', error=p_error, updated_at=now() where id=w.id;
    perform notify(w.user_id,'withdrawal','Retrait échoué','Les fonds ont été libérés. '||coalesce(p_error,''));
    return null;
  end if;
end $$;

create or replace function mark_withdrawal(p_reference text,p_status text,p_provider_ref text) returns void
language sql security definer set search_path=public as
$$ update withdrawal_requests set status=p_status, provider_reference=coalesce(p_provider_ref,provider_reference), updated_at=now() where reference=p_reference and status in ('en_attente','en_traitement') $$;

-- ===== Paiements marchands / demandes de paiement =====
create table if not exists payment_requests(
  id uuid primary key default gen_random_uuid(),
  code text not null unique default ('PR'||upper(encode(gen_random_bytes(5),'hex'))),
  merchant_id uuid not null references profiles(id), business_id uuid,
  amount numeric(20,2) not null check (amount>0), currency text not null, note text, external_ref text,
  status text not null default 'en_attente' check (status in ('en_attente','payee','annulee','expiree')),
  paid_by uuid references profiles(id), ledger_tx_id uuid,
  expires_at timestamptz not null default (now()+interval '7 days'), created_at timestamptz not null default now()
);
create table if not exists merchant_payments(
  id uuid primary key default gen_random_uuid(), payment_request_id uuid references payment_requests(id), ledger_tx_id uuid, created_at timestamptz default now()
);

create or replace function create_payment_request(p_amount numeric,p_currency text,p_note text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r payment_requests;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  insert into payment_requests(merchant_id,amount,currency,note) values(uid,p_amount,p_currency,p_note) returning * into r;
  insert into user_roles(user_id,role) values(uid,'merchant') on conflict do nothing;
  return jsonb_build_object('code',r.code,'amount',r.amount,'currency',r.currency);
end $$;

create or replace function lookup_payment_request(p_code text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare r payment_requests; n text;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into r from payment_requests where code=upper(trim(p_code));
  if not found then return jsonb_build_object('found',false); end if;
  if r.business_id is not null then select legal_name into n from businesses where id=r.business_id;
  else select coalesce(nullif(full_name,''),'Marchand KATKOB') into n from profiles where id=r.merchant_id; end if;
  return jsonb_build_object('found',true,'code',r.code,'amount',r.amount,'currency',r.currency,'note',r.note,'merchant',n,
    'status',case when r.status='en_attente' and r.expires_at<now() then 'expiree' else r.status end);
end $$;

create or replace function pay_payment_request(p_code text,p_idem text default null) returns uuid
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r payment_requests; v_fee numeric; v_com numeric; v_tx uuid; pacc uuid; macc uuid; v_avail numeric; v_key text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  select * into r from payment_requests where code=upper(trim(p_code)) for update;
  if not found then raise exception 'PAYMENT_REQUEST_NOT_FOUND'; end if;
  if r.status='payee' then return r.ledger_tx_id; end if;
  if r.status<>'en_attente' or r.expires_at<now() then raise exception 'PAYMENT_REQUEST_CLOSED'; end if;
  if r.merchant_id=uid then raise exception 'SELF_TRANSFER'; end if;
  perform enforce_limits(uid,'transfer',r.amount,r.currency);
  v_fee := quote_fee('merchant_payment',r.amount,r.currency);
  pacc := user_acc(uid,r.currency);
  macc := case when r.business_id is not null then (select id from ledger_accounts where business_id=r.business_id and currency=r.currency) else user_acc(r.merchant_id,r.currency) end;
  perform 1 from ledger_accounts where id in (pacc,macc) order by id for update;
  select balance-reserved into v_avail from ledger_accounts where id=pacc;
  if v_avail<r.amount then raise exception 'INSUFFICIENT_FUNDS'; end if;
  v_com := referral_total(r.merchant_id,v_fee);
  v_key := 'pr:'||r.code;
  v_tx := ledger_post('merchant_payment',r.currency,r.amount,v_fee,uid,r.merchant_id,coalesce(r.note,'Paiement '||r.code),v_key,jsonb_build_object('code',r.code,'business_id',r.business_id),
    jsonb_build_array(jsonb_build_object('account',pacc,'direction','debit','amount',r.amount),
                      jsonb_build_object('account',macc,'direction','credit','amount',r.amount-v_fee)) || fee_entries(v_fee,v_com,r.currency));
  update payment_requests set status='payee', paid_by=uid, ledger_tx_id=v_tx where id=r.id;
  insert into merchant_payments(payment_request_id,ledger_tx_id) values(r.id,v_tx);
  perform referral_record(v_tx,r.merchant_id,v_fee,r.currency);
  perform apply_cashback(v_tx,uid,r.merchant_id,r.amount,r.currency);
  perform after_financial_tx(v_tx);
  perform notify(r.merchant_id,'payment','Paiement reçu',r.amount||' '||r.currency||' ('||r.code||')');
  return v_tx;
end $$;

create or replace function cancel_payment_request(p_code text) returns void language sql security definer set search_path=public as
$$ update payment_requests set status='annulee' where code=upper(trim(p_code)) and merchant_id=auth.uid() and status='en_attente' $$;

-- ===== Split payment =====
create table if not exists split_payments(
  id uuid primary key default gen_random_uuid(), organizer_id uuid not null references profiles(id), title text not null,
  total numeric(20,2) not null check (total>0), currency text not null,
  status text not null default 'ouvert' check (status in ('ouvert','regle','annule')),
  deadline timestamptz not null, created_at timestamptz not null default now()
);
create table if not exists split_participants(
  id uuid primary key default gen_random_uuid(), split_id uuid not null references split_payments(id) on delete cascade,
  user_id uuid not null references profiles(id), share numeric(20,2) not null check (share>0),
  paid boolean not null default false, paid_at timestamptz, refunded boolean not null default false, ledger_tx_id uuid, unique(split_id,user_id)
);
create or replace function create_split(p_title text,p_total numeric,p_currency text,p_identifiers text[],p_days int default 7) returns uuid
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); s uuid; ids uuid[]:='{}'; i text; rid uuid; n int; share numeric; k int:=0; v text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_total<=0 then raise exception 'INVALID_AMOUNT'; end if;
  foreach i in array p_identifiers loop
    v:=lower(trim(i)); continue when v='';
    select id into rid from profiles where status='active' and id<>uid and (lower(email)=v or phone=trim(i) or lower(username)=v or id::text=v) limit 1;
    if rid is null then raise exception 'RECIPIENT_NOT_FOUND'; end if;
    if not (rid = any(ids)) then ids := ids || rid; end if;
  end loop;
  n := coalesce(array_length(ids,1),0);
  if n<1 then raise exception 'PARTICIPANTS_REQUIRED'; end if;
  share := round(p_total/n,2);
  insert into split_payments(organizer_id,title,total,currency,deadline) values(uid,p_title,p_total,p_currency,now()+make_interval(days=>greatest(p_days,1))) returning id into s;
  foreach rid in array ids loop
    k:=k+1;
    insert into split_participants(split_id,user_id,share) values(s,rid,case when k=n then p_total-share*(n-1) else share end);
    perform notify(rid,'split','Partage de paiement',p_title||': votre part est de '||case when k=n then p_total-share*(n-1) else share end||' '||p_currency);
  end loop;
  return s;
end $$;

create or replace function settle_split_if_complete(p_split uuid) returns void language plpgsql security definer set search_path=public as $$
declare s split_payments; v_tx uuid;
begin
  select * into s from split_payments where id=p_split for update;
  if s.status<>'ouvert' then return; end if;
  if exists(select 1 from split_participants where split_id=p_split and not paid) then return; end if;
  v_tx := ledger_post('split_settlement',s.currency,s.total,0,s.organizer_id,null,'Split: '||s.title,'split:'||s.id,'{}'::jsonb,
    jsonb_build_array(jsonb_build_object('account',sys_account('pending',s.currency),'direction','debit','amount',s.total),
                      jsonb_build_object('account',user_acc(s.organizer_id,s.currency),'direction','credit','amount',s.total)));
  update split_payments set status='regle' where id=p_split;
  perform notify(s.organizer_id,'split','Partage réglé',s.title||': '||s.total||' '||s.currency||' reçus');
end $$;

create or replace function pay_split_share(p_split uuid) returns void language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); s split_payments; p split_participants; acc uuid; v_avail numeric; v_tx uuid;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into s from split_payments where id=p_split;
  if s.status<>'ouvert' or s.deadline<now() then raise exception 'SPLIT_CLOSED'; end if;
  select * into p from split_participants where split_id=p_split and user_id=uid for update;
  if not found then raise exception 'FORBIDDEN'; end if;
  if p.paid then return; end if;
  acc := user_acc(uid,s.currency);
  perform 1 from ledger_accounts where id=acc for update;
  select balance-reserved into v_avail from ledger_accounts where id=acc;
  if v_avail<p.share then raise exception 'INSUFFICIENT_FUNDS'; end if;
  v_tx := ledger_post('split_share',s.currency,p.share,0,uid,s.organizer_id,'Split: '||s.title,'splitshare:'||p.id,'{}'::jsonb,
    jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',p.share),
                      jsonb_build_object('account',sys_account('pending',s.currency),'direction','credit','amount',p.share)));
  update split_participants set paid=true, paid_at=now(), ledger_tx_id=v_tx where id=p.id;
  perform settle_split_if_complete(p_split);
end $$;

create or replace function cancel_split(p_split uuid) returns void language plpgsql security definer set search_path=public as $$
declare s split_payments; p record;
begin
  select * into s from split_payments where id=p_split for update;
  if not found or s.status<>'ouvert' then raise exception 'SPLIT_CLOSED'; end if;
  if s.organizer_id<>auth.uid() and not is_admin() and s.deadline>=now() then raise exception 'FORBIDDEN'; end if;
  for p in select * from split_participants where split_id=p_split and paid and not refunded loop
    perform ledger_post('split_refund',s.currency,p.share,0,s.organizer_id,p.user_id,'Remboursement split: '||s.title,'splitref:'||p.id,'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('pending',s.currency),'direction','debit','amount',p.share),
                        jsonb_build_object('account',user_acc(p.user_id,s.currency),'direction','credit','amount',p.share)));
    update split_participants set refunded=true where id=p.id;
  end loop;
  update split_payments set status='annule' where id=p_split;
end $$;

-- ===== Services (recharges, factures, produits numériques, chargement carte) =====
create table if not exists service_orders(  -- couvre airtime_orders et digital_orders
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  kind text not null check (kind in ('airtime','bill','digital','card_load')),
  provider text not null, target text not null,
  amount numeric(20,2) not null check (amount>0), currency text not null, fee numeric(20,2) not null default 0,
  reference text not null unique, provider_reference text,
  status text not null default 'en_attente' check (status in ('en_attente','en_traitement','confirmee','echouee','annulee')),
  error text, ledger_tx_id uuid, metadata jsonb not null default '{}', created_at timestamptz not null default now()
);
create table if not exists digital_products(
  id uuid primary key default gen_random_uuid(), vendor text not null, name text not null, description text,
  price numeric(20,2) not null, currency text not null, available boolean not null default true, created_at timestamptz default now()
);

create or replace function create_service_order(p_kind text,p_provider text,p_target text,p_amount numeric,p_currency text,p_meta jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_fee numeric; acc uuid; v_avail numeric; o service_orders;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  v_fee := quote_fee('service_'||p_kind,p_amount,p_currency);
  acc := user_acc(uid,p_currency);
  perform 1 from ledger_accounts where id=acc for update;
  select balance-reserved into v_avail from ledger_accounts where id=acc;
  if v_avail<p_amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  update ledger_accounts set reserved=reserved+p_amount+v_fee where id=acc;
  insert into service_orders(user_id,kind,provider,target,amount,currency,fee,reference,metadata)
    values(uid,p_kind,p_provider,p_target,p_amount,p_currency,v_fee,'SVC-'||upper(encode(gen_random_bytes(6),'hex')),coalesce(p_meta,'{}')) returning * into o;
  insert into balance_reservations(account_id,amount,ref_type,ref_id) values(acc,p_amount+v_fee,'service',o.id);
  return jsonb_build_object('id',o.id,'reference',o.reference,'fee',o.fee);
end $$;

create or replace function finalize_service_order(p_reference text,p_success boolean,p_provider_ref text,p_error text) returns uuid
language plpgsql security definer set search_path=public as $$
declare o service_orders; acc uuid; v_com numeric; v_tx uuid;
begin
  select * into o from service_orders where reference=p_reference for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if o.status in ('confirmee','echouee','annulee') then return o.ledger_tx_id; end if;
  acc := user_acc(o.user_id,o.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-(o.amount+o.fee) where id=acc;
  update balance_reservations set status=case when p_success then 'consumed' else 'released' end where ref_type='service' and ref_id=o.id;
  if p_success then
    v_com := referral_total(o.user_id,o.fee);
    v_tx := ledger_post(o.kind,o.currency,o.amount,o.fee,o.user_id,null,o.kind||' '||o.target,'svc:'||o.reference,jsonb_build_object('provider',o.provider,'target',o.target),
      jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',o.amount+o.fee),
                        jsonb_build_object('account',sys_account('provider_settlement',o.currency),'direction','credit','amount',o.amount)) || fee_entries(o.fee,v_com,o.currency));
    update service_orders set status='confirmee', provider_reference=p_provider_ref, ledger_tx_id=v_tx where id=o.id;
    perform referral_record(v_tx,o.user_id,o.fee,o.currency);
    perform after_financial_tx(v_tx);
    perform notify(o.user_id,o.kind,'Opération confirmée',o.kind||' '||o.target||' : '||o.amount||' '||o.currency);
    return v_tx;
  end if;
  update service_orders set status='echouee', error=p_error where id=o.id;
  perform notify(o.user_id,o.kind,'Opération échouée','Fonds libérés. '||coalesce(p_error,''));
  return null;
end $$;

-- ===== Remboursements (écritures compensatoires, jamais de modification) =====
create table if not exists refunds(
  id uuid primary key default gen_random_uuid(), original_tx_id uuid not null unique references ledger_transactions(id),
  refund_tx_id uuid, reason text, created_by uuid, created_at timestamptz default now()
);
create or replace function admin_refund(p_tx uuid,p_reason text) returns uuid language plpgsql security definer set search_path=public as $$
declare t ledger_transactions; v_ent jsonb; v_new uuid; c record;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select * into t from ledger_transactions where id=p_tx;
  if not found then raise exception 'TX_NOT_FOUND'; end if;
  if t.type in ('refund') then raise exception 'NOT_REFUNDABLE'; end if;
  if exists(select 1 from refunds where original_tx_id=p_tx) then raise exception 'ALREADY_REFUNDED'; end if;
  select jsonb_agg(jsonb_build_object('account',account_id,'direction',case direction when 'debit' then 'credit' else 'debit' end,'amount',amount)) into v_ent from ledger_entries where transaction_id=p_tx;
  v_new := ledger_post('refund',t.currency,t.amount,0,t.initiator_id,t.counterparty_id,'Remboursement '||t.reference,'refund:'||p_tx,jsonb_build_object('original',p_tx,'reason',p_reason),v_ent);
  insert into refunds(original_tx_id,refund_tx_id,reason,created_by) values(p_tx,v_new,p_reason,auth.uid());
  update referral_commissions set status='annulee' where tx_id=p_tx and status<>'versee';
  for c in select * from cashback_transactions where source_tx=p_tx and status='creditee' loop
    perform ledger_post('cashback_reversal',c.currency,c.amount,0,c.user_id,null,'Reprise cashback','cbrev:'||c.id,'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',user_acc(c.user_id,c.currency),'direction','debit','amount',c.amount),
                        jsonb_build_object('account',sys_account('cashback_pool',c.currency),'direction','credit','amount',c.amount)));
    update cashback_transactions set status='reprise' where id=c.id;
  end loop;
  perform audit('refund','ledger_transactions',p_tx::text,p_reason,jsonb_build_object('refund_tx',v_new));
  return v_new;
end $$;

-- ===== Budget & statistiques =====
create table if not exists budgets(
  user_id uuid not null references profiles(id) on delete cascade, currency text not null, monthly_limit numeric(20,2) not null check (monthly_limit>0), primary key(user_id,currency)
);
create or replace function set_budget(p_currency text,p_limit numeric) returns void language sql security definer set search_path=public as
$$ insert into budgets(user_id,currency,monthly_limit) values(auth.uid(),p_currency,p_limit) on conflict(user_id,currency) do update set monthly_limit=excluded.monthly_limit $$;

create or replace function spending_stats(p_from timestamptz,p_to timestamptz,p_currency text) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare uid uuid:=auth.uid(); v_in numeric; v_out numeric; bytype jsonb; byday jsonb;
begin
  select coalesce(sum(net_amount) filter (where direction='credit'),0), coalesce(sum(net_amount) filter (where direction='debit'),0)
    into v_in,v_out from v_my_transactions where currency=p_currency and created_at>=p_from and created_at<p_to and type not in ('refund');
  select coalesce(jsonb_agg(jsonb_build_object('type',type,'total',tot) order by tot desc),'[]') into bytype from
    (select type, sum(net_amount) tot from v_my_transactions where direction='debit' and currency=p_currency and created_at>=p_from and created_at<p_to group by type) q;
  select coalesce(jsonb_agg(jsonb_build_object('day',d,'out',o,'in',i) order by d),'[]') into byday from
    (select date_trunc('day',created_at)::date d, coalesce(sum(net_amount) filter (where direction='debit'),0) o, coalesce(sum(net_amount) filter (where direction='credit'),0) i
       from v_my_transactions where currency=p_currency and created_at>=p_from and created_at<p_to group by 1) q;
  return jsonb_build_object('income',v_in,'spending',v_out,'by_type',bytype,'by_day',byday);
end $$;
