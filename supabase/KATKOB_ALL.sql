-- KATKOB 001 — extensions, paramètres applicatifs
create extension if not exists pgcrypto;

create table if not exists application_settings(
  key text primary key,
  value jsonb not null,
  description text,
  updated_at timestamptz not null default now()
);

insert into application_settings(key,value,description) values
 ('launch_date', to_jsonb(to_char(now(),'YYYY-MM-DD')), 'Date de lancement: début de la phase de lancement du parrainage'),
 ('referral_launch_months','6'::jsonb,'Durée de la phase de lancement (mois)'),
 ('referral_rules','{"launch":{"l1":0.15},"normal":{"l1":0.20,"l1_elite":0.25,"l2":0.05,"l3":0.02},"ambassador_threshold":20,"elite_threshold":100}'::jsonb,'Règles de parrainage (à valider juridiquement avant activation)'),
 ('points_rules','{"HTG":0.01,"USD":1}'::jsonb,'Points de fidélité par unité de devise'),
 ('modules_state','{"auth":"operationnel","wallet":"operationnel","transfers":"operationnel","payments":"operationnel","moncash":"configuration_requise","natcash":"configuration_requise","cards":"configuration_requise","kyc_provider":"configuration_requise","airtime":"configuration_requise","bills":"configuration_requise","digital":"configuration_requise","sms":"configuration_requise","push":"configuration_requise"}'::jsonb,'État de chaque module: operationnel | configuration_requise | indisponible'),
 ('official_channels','{"whatsapp":"","telegram":"","instagram":"","facebook":"","x":"","youtube":"","website":"https://katkob.cash"}'::jsonb,'Canaux officiels (liens)'),
 ('support_hours','"Support par tickets. Aucune couverture 24/7 annoncée."'::jsonb,'Texte de support')
on conflict (key) do nothing;
-- KATKOB 002 — profils, rôles, KYC, sécurité
create table if not exists profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text, username text, email text, phone text,
  country text default 'HT', address text, birth_date date, avatar_url text,
  primary_currency text not null default 'HTG' check (primary_currency in ('HTG','USD')),
  locale text not null default 'fr' check (locale in ('fr','ht','en')),
  status text not null default 'active' check (status in ('active','restricted','suspended','closed')),
  kyc_status text not null default 'non_verifie' check (kyc_status in ('non_verifie','en_cours','verifie','refuse','restreint')),
  kyc_level int not null default 0 check (kyc_level between 0 and 3),
  referral_code text not null unique,
  referred_by uuid references profiles(id),
  is_ambassador boolean not null default false,
  is_elite boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists ux_profiles_phone on profiles(phone) where phone is not null and phone<>'';
create unique index if not exists ux_profiles_username on profiles(lower(username)) where username is not null;

create table if not exists user_roles(
  user_id uuid not null references profiles(id) on delete cascade,
  role text not null check (role in ('user','merchant','business','ambassador','support','admin')),
  primary key(user_id, role)
);

create or replace function is_admin() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role='admin') $$;
create or replace function is_staff() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role in ('admin','support')) $$;

create or replace function gen_referral_code() returns text language plpgsql as $$
declare c text;
begin
  loop
    c := 'KTK'||upper(substr(encode(gen_random_bytes(4),'hex'),1,6));
    exit when not exists(select 1 from profiles where referral_code=c);
  end loop;
  return c;
end $$;

create table if not exists user_kyc(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  doc_type text not null check (doc_type in ('carte_identite','passeport','permis','autre')),
  full_name text, birth_date date, address text, country text,
  status text not null default 'en_cours' check (status in ('en_cours','verifie','refuse','restreint','complement_requis')),
  provider_ref text, submitted_at timestamptz not null default now(), decided_at timestamptz
);
create table if not exists kyc_documents(
  id uuid primary key default gen_random_uuid(),
  kyc_id uuid not null references user_kyc(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  kind text not null check (kind in ('id_front','id_back','selfie','address_proof','other')),
  storage_path text not null, created_at timestamptz not null default now()
);
create table if not exists kyc_reviews(
  id uuid primary key default gen_random_uuid(),
  kyc_id uuid not null references user_kyc(id) on delete cascade,
  reviewer_id uuid references profiles(id), decision text not null, note text,
  created_at timestamptz not null default now()
);
create table if not exists user_devices(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  device_label text, platform text, last_seen timestamptz not null default now(),
  unique(user_id, device_label)
);
create table if not exists security_events(
  id bigserial primary key,
  user_id uuid references profiles(id) on delete cascade,
  event text not null, detail jsonb default '{}', created_at timestamptz not null default now()
);
create table if not exists admin_audit_logs(
  id bigserial primary key,
  admin_id uuid, action text not null, target_type text, target_id text,
  reason text, detail jsonb default '{}', created_at timestamptz not null default now()
);

create or replace function audit(p_action text,p_type text,p_target text,p_reason text,p_detail jsonb default '{}') returns void
language sql security definer set search_path=public as
$$ insert into admin_audit_logs(admin_id,action,target_type,target_id,reason,detail) values(auth.uid(),p_action,p_type,p_target,p_reason,p_detail) $$;

create or replace function assert_active(p_uid uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from profiles where id=p_uid and status='active') then raise exception 'ACCOUNT_RESTRICTED'; end if;
end $$;

create or replace function attach_referral(p_code text) returns void language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r uuid; cur uuid; i int:=0;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if exists(select 1 from profiles where id=uid and referred_by is not null) then raise exception 'REFERRAL_ALREADY_SET'; end if;
  select id into r from profiles where referral_code=upper(trim(p_code));
  if r is null then raise exception 'REFERRAL_CODE_INVALID'; end if;
  if r=uid then raise exception 'SELF_REFERRAL'; end if;
  cur:=r;
  while cur is not null and i<20 loop
    if cur=uid then raise exception 'REFERRAL_CYCLE'; end if;
    select referred_by into cur from profiles where id=cur; i:=i+1;
  end loop;
  update profiles set referred_by=r where id=uid;
  insert into referral_relationships(referrer_id,referee_id) values(r,uid) on conflict do nothing;
end $$;

create or replace function submit_kyc(p_doc_type text,p_docs jsonb,p_full_name text,p_birth_date date,p_address text,p_country text) returns uuid
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); k uuid; e record;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into user_kyc(user_id,doc_type,full_name,birth_date,address,country) values(uid,p_doc_type,p_full_name,p_birth_date,p_address,p_country) returning id into k;
  for e in select key, value#>>'{}' as path from jsonb_each(p_docs) loop
    if left(e.path, length(uid::text)+1) <> uid::text||'/' then raise exception 'FORBIDDEN'; end if;
    insert into kyc_documents(kyc_id,user_id,kind,storage_path) values(k,uid,e.key,e.path);
  end loop;
  update profiles set kyc_status='en_cours', full_name=coalesce(nullif(p_full_name,''),full_name), birth_date=coalesce(p_birth_date,birth_date), address=coalesce(nullif(p_address,''),address), country=coalesce(nullif(p_country,''),country), updated_at=now() where id=uid;
  return k;
end $$;

create or replace function admin_review_kyc(p_kyc uuid,p_decision text,p_note text,p_level int) returns void
language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_decision not in ('verifie','refuse','restreint','complement_requis') then raise exception 'INVALID_DECISION'; end if;
  select user_id into u from user_kyc where id=p_kyc;
  update user_kyc set status=p_decision, decided_at=now() where id=p_kyc;
  insert into kyc_reviews(kyc_id,reviewer_id,decision,note) values(p_kyc,auth.uid(),p_decision,p_note);
  update profiles set kyc_status=case p_decision when 'complement_requis' then 'en_cours' else p_decision end,
         kyc_level=case when p_decision='verifie' then greatest(1,coalesce(p_level,1)) else kyc_level end where id=u;
  perform notify(u,'kyc','Vérification d''identité','Décision: '||p_decision||coalesce(' — '||p_note,''));
  perform audit('kyc_review','user_kyc',p_kyc::text,p_note,jsonb_build_object('decision',p_decision,'level',p_level));
end $$;

create or replace function register_device(p_label text,p_platform text) returns void language sql security definer set search_path=public as
$$ insert into user_devices(user_id,device_label,platform) values(auth.uid(),p_label,p_platform)
   on conflict(user_id,device_label) do update set last_seen=now() $$;
create or replace function log_security_event(p_event text,p_detail jsonb default '{}') returns void language sql security definer set search_path=public as
$$ insert into security_events(user_id,event,detail) values(auth.uid(),p_event,p_detail) $$;

create or replace function resolve_recipient(p_identifier text) returns jsonb language plpgsql security definer set search_path=public as $$
declare r record; v text:=lower(trim(p_identifier));
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into r from profiles where status='active' and id<>auth.uid() and (lower(email)=v or phone=trim(p_identifier) or lower(username)=v or id::text=v) limit 1;
  if not found then return jsonb_build_object('found',false); end if;
  return jsonb_build_object('found',true,'name',coalesce(nullif(r.full_name,''),'Utilisateur KATKOB'),'verified',r.kyc_status='verifie');
end $$;
-- KATKOB 003 — grand livre à double entrée, portefeuilles, frais, plafonds
create table if not exists ledger_accounts(
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('user','business','reserve','fees','commissions','provider_settlement','pending','refunds','cashback_pool')),
  owner_id uuid references profiles(id) on delete restrict,
  business_id uuid,
  currency text not null check (currency in ('HTG','USD')),
  balance numeric(20,4) not null default 0,
  reserved numeric(20,4) not null default 0,
  created_at timestamptz not null default now(),
  constraint chk_funds check (kind not in ('user','business') or (balance>=0 and reserved>=0 and balance-reserved>=0))
);
create unique index if not exists ux_acc_system on ledger_accounts(kind,currency) where owner_id is null and business_id is null;
create unique index if not exists ux_acc_user on ledger_accounts(owner_id,kind,currency) where owner_id is not null;
create unique index if not exists ux_acc_biz on ledger_accounts(business_id,currency) where business_id is not null;

create table if not exists wallets(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  currency text not null check (currency in ('HTG','USD')),
  account_id uuid not null unique references ledger_accounts(id),
  created_at timestamptz not null default now(),
  unique(user_id,currency)
);
create table if not exists wallet_accounts(  -- alias documentaire: comptes secondaires futurs
  id uuid primary key default gen_random_uuid(), wallet_id uuid references wallets(id) on delete cascade, label text, created_at timestamptz default now()
);

create table if not exists ledger_transactions(
  id uuid primary key default gen_random_uuid(),
  type text not null,
  status text not null default 'confirmee' check (status in ('initiee','en_attente','en_traitement','confirmee','echouee','annulee','remboursee','en_litige','en_verification')),
  reference text not null unique default ('KTK-'||upper(encode(gen_random_bytes(6),'hex'))),
  idempotency_key text unique,
  currency text not null, amount numeric(20,4) not null, fee numeric(20,4) not null default 0,
  initiator_id uuid references profiles(id), counterparty_id uuid references profiles(id),
  note text, metadata jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create table if not exists ledger_entries(
  id bigserial primary key,
  transaction_id uuid not null references ledger_transactions(id),
  account_id uuid not null references ledger_accounts(id),
  direction text not null check (direction in ('debit','credit')),
  amount numeric(20,4) not null check (amount>0),
  created_at timestamptz not null default now()
);
create index if not exists ix_entries_tx on ledger_entries(transaction_id);
create index if not exists ix_entries_acc on ledger_entries(account_id, created_at desc);
create index if not exists ix_ltx_initiator on ledger_transactions(initiator_id, created_at desc);
create index if not exists ix_ltx_counter on ledger_transactions(counterparty_id, created_at desc);

create or replace function forbid_mutation() returns trigger language plpgsql as $$ begin raise exception 'LEDGER_IMMUTABLE'; end $$;
drop trigger if exists trg_entries_immutable on ledger_entries;
create trigger trg_entries_immutable before update or delete on ledger_entries for each row execute function forbid_mutation();
drop trigger if exists trg_ltx_immutable on ledger_transactions;
create trigger trg_ltx_immutable before update or delete on ledger_transactions for each row execute function forbid_mutation();

create or replace function create_wallet(p_uid uuid,p_cur text) returns uuid language plpgsql security definer set search_path=public as $$
declare a uuid; w uuid;
begin
  select id into w from wallets where user_id=p_uid and currency=p_cur;
  if w is not null then return w; end if;
  insert into ledger_accounts(kind,owner_id,currency) values('user',p_uid,p_cur) returning id into a;
  insert into wallets(user_id,currency,account_id) values(p_uid,p_cur,a) returning id into w;
  return w;
end $$;

create or replace function sys_account(p_kind text,p_cur text) returns uuid language plpgsql security definer set search_path=public as $$
declare v uuid;
begin
  select id into v from ledger_accounts where kind=p_kind and currency=p_cur and owner_id is null and business_id is null;
  if v is null then
    insert into ledger_accounts(kind,currency) values(p_kind,p_cur) on conflict do nothing;
    select id into v from ledger_accounts where kind=p_kind and currency=p_cur and owner_id is null and business_id is null;
  end if;
  return v;
end $$;

create or replace function user_acc(p_uid uuid,p_cur text) returns uuid language sql stable security definer set search_path=public as
$$ select account_id from wallets where user_id=p_uid and currency=p_cur $$;

-- Écriture comptable atomique et équilibrée. p_entries: [{account,direction,amount}]
create or replace function ledger_post(p_type text,p_cur text,p_amount numeric,p_fee numeric,p_initiator uuid,p_counter uuid,p_note text,p_idem text,p_meta jsonb,p_entries jsonb) returns uuid
language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_deb numeric; v_cred numeric; r record; v_cur text;
begin
  if p_idem is not null then
    select id into v_id from ledger_transactions where idempotency_key=p_idem;
    if found then return v_id; end if;
  end if;
  select coalesce(sum((x->>'amount')::numeric) filter (where x->>'direction'='debit'),0),
         coalesce(sum((x->>'amount')::numeric) filter (where x->>'direction'='credit'),0)
    into v_deb,v_cred from jsonb_array_elements(p_entries) x;
  if v_deb<>v_cred or v_deb<=0 then raise exception 'ENTRIES_UNBALANCED'; end if;
  perform 1 from ledger_accounts where id in (select (x->>'account')::uuid from jsonb_array_elements(p_entries) x) order by id for update;
  insert into ledger_transactions(type,currency,amount,fee,initiator_id,counterparty_id,note,idempotency_key,metadata)
    values(p_type,p_cur,p_amount,coalesce(p_fee,0),p_initiator,p_counter,p_note,p_idem,coalesce(p_meta,'{}')) returning id into v_id;
  for r in select (x->>'account')::uuid acc, x->>'direction' dir, (x->>'amount')::numeric amt from jsonb_array_elements(p_entries) x loop
    select currency into v_cur from ledger_accounts where id=r.acc;
    if v_cur is distinct from p_cur then raise exception 'CURRENCY_MISMATCH'; end if;
    insert into ledger_entries(transaction_id,account_id,direction,amount) values(v_id,r.acc,r.dir,r.amt);
    update ledger_accounts set balance=balance+case when r.dir='credit' then r.amt else -r.amt end where id=r.acc;
  end loop;
  return v_id;
end $$;

create table if not exists fee_schedules(
  id uuid primary key default gen_random_uuid(),
  tx_type text not null, currency text,
  percent numeric(8,4) not null default 0, fixed numeric(20,4) not null default 0,
  min_fee numeric(20,4) not null default 0, max_fee numeric(20,4),
  active boolean not null default true, version int not null default 1,
  valid_from timestamptz not null default now(), created_by uuid, reason text
);
create table if not exists fee_schedule_versions(like fee_schedules including all);
create table if not exists transaction_fees(
  id bigserial primary key, transaction_id uuid references ledger_transactions(id), fee numeric(20,4), commission numeric(20,4), created_at timestamptz default now()
);

create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric
language plpgsql stable security definer set search_path=public as $$
declare f record; v numeric;
begin
  select * into f from fee_schedules where tx_type=p_type and active and (currency=p_currency or currency is null)
    order by (currency is not null) desc, version desc limit 1;
  if not found then return 0; end if;
  v := round(p_amount*f.percent/100 + f.fixed, 2);
  if v<f.min_fee then v:=f.min_fee; end if;
  if f.max_fee is not null and v>f.max_fee then v:=f.max_fee; end if;
  return v;
end $$;

create table if not exists tx_limits(
  kyc_level int not null, tx_type text not null, currency text not null,
  per_tx numeric(20,2) not null, per_day numeric(20,2) not null,
  primary key(kyc_level,tx_type,currency)
);
create or replace function enforce_limits(p_uid uuid,p_type text,p_amount numeric,p_cur text) returns void
language plpgsql security definer set search_path=public as $$
declare lvl int; l record; used numeric;
begin
  select kyc_level into lvl from profiles where id=p_uid;
  select * into l from tx_limits where kyc_level=lvl and tx_type=p_type and currency=p_cur;
  if not found then return; end if;
  if p_amount>l.per_tx then raise exception 'LIMIT_EXCEEDED'; end if;
  select coalesce(sum(amount),0) into used from ledger_transactions
    where initiator_id=p_uid and type=p_type and currency=p_cur and created_at>=date_trunc('day',now());
  select used+coalesce(sum(amount),0) into used from withdrawal_requests
    where p_type='withdrawal' and user_id=p_uid and currency=p_cur and status in ('en_attente','en_traitement') and created_at>=date_trunc('day',now());
  if used+p_amount>l.per_day then raise exception 'LIMIT_EXCEEDED'; end if;
end $$;

create or replace function fee_entries(p_fee numeric,p_com numeric,p_cur text) returns jsonb language sql security definer set search_path=public as $$
  select coalesce(jsonb_agg(e),'[]'::jsonb) from (
    select jsonb_build_object('account',sys_account('fees',p_cur),'direction','credit','amount',p_fee-p_com) e where p_fee-p_com>0
    union all
    select jsonb_build_object('account',sys_account('commissions',p_cur),'direction','credit','amount',p_com) where p_com>0
  ) s $$;

-- Vue historique de l'utilisateur connecté (filtrée par auth.uid())
create or replace view v_my_transactions as
select t.id, t.type, t.status, t.reference, t.currency, t.amount, t.fee, t.note, t.created_at, t.metadata,
       e.direction, e.amount as net_amount,
       case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end as other_id,
       (select p.full_name from profiles p where p.id=case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end) as other_name
from ledger_entries e
join ledger_accounts a on a.id=e.account_id and a.kind='user' and a.owner_id=auth.uid()
join ledger_transactions t on t.id=e.transaction_id;
-- KATKOB 004 — dépôts, retraits, transferts, paiements, split, services, remboursements
create table if not exists payment_providers(
  provider text primary key, label text, state text not null default 'configuration_requise', last_sync timestamptz, last_error text
);
insert into payment_providers(provider,label) values('moncash','MonCash'),('natcash','NatCash'),('card_issuer','Émetteur de cartes'),('kyc','Fournisseur KYC'),('services','Recharges et factures') on conflict do nothing;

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
  provider text not null check (provider in ('moncash','natcash')),
  amount numeric(20,2) not null check (amount>0), currency text not null, fee numeric(20,2) not null default 0,
  phone text, reference text not null unique, provider_reference text, payment_url text,
  status text not null default 'initiee' check (status in ('initiee','en_attente','en_traitement','confirmee','echouee','annulee')),
  ledger_tx_id uuid, error text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists withdrawal_requests(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  provider text not null check (provider in ('moncash','natcash')),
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
  if p_provider not in ('moncash','natcash') then raise exception 'PROVIDER_INVALID'; end if;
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
  if p_provider not in ('moncash','natcash') then raise exception 'PROVIDER_INVALID'; end if;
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
-- KATKOB 005 — parrainage, ambassadeurs, cashback, fidélité, missions, épargne
create table if not exists referral_codes(  -- historique; le code actif est profiles.referral_code
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, code text not null unique, created_at timestamptz default now()
);
create table if not exists referral_relationships(
  id uuid primary key default gen_random_uuid(),
  referrer_id uuid not null references profiles(id), referee_id uuid not null unique references profiles(id),
  created_at timestamptz not null default now(), check (referrer_id<>referee_id)
);
create table if not exists referral_commissions(
  id uuid primary key default gen_random_uuid(),
  tx_id uuid not null references ledger_transactions(id), beneficiary_id uuid not null references profiles(id), payer_id uuid not null references profiles(id),
  level int not null check (level between 1 and 3), rate numeric(8,5) not null, amount numeric(20,4) not null, currency text not null,
  status text not null default 'disponible' check (status in ('en_attente','confirmee','disponible','versee','annulee')),
  paid_tx_id uuid, created_at timestamptz not null default now()
);
create index if not exists ix_refcom_ben on referral_commissions(beneficiary_id,status);
create table if not exists ambassador_applications(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), motivation text, status text not null default 'en_attente' check (status in ('en_attente','approuvee','refusee')), created_at timestamptz default now()
);
create table if not exists ambassador_status_history(
  id bigserial primary key, user_id uuid not null references profiles(id), is_ambassador boolean, is_elite boolean, active_direct int, created_at timestamptz default now()
);
create table if not exists referral_monthly_statistics(
  user_id uuid not null references profiles(id), month text not null, active_direct int not null default 0, primary key(user_id,month)
);

create or replace function referral_plan(p_payer uuid,p_fee numeric) returns table(beneficiary uuid,lvl int,rate numeric,amount numeric)
language plpgsql stable security definer set search_path=public as $$
declare rules jsonb; v_launch boolean; l1 uuid; l2 uuid; l3 uuid; el boolean; r1 numeric;
begin
  if coalesce(p_fee,0)<=0 then return; end if;
  select value into rules from application_settings where key='referral_rules';
  v_launch := now() < ((select (value#>>'{}')::date from application_settings where key='launch_date')
                       + make_interval(months=>(select (value#>>'{}')::int from application_settings where key='referral_launch_months')));
  select referred_by into l1 from profiles where id=p_payer;
  if l1 is null then return; end if;
  select referred_by, is_elite into l2, el from profiles where id=l1;
  -- note: l2 = parrain du parrain; el = statut Elite du parrain direct
  if v_launch then
    return query select l1,1,(rules->'launch'->>'l1')::numeric, round(p_fee*(rules->'launch'->>'l1')::numeric,4);
    return;
  end if;
  r1 := case when el then (rules->'normal'->>'l1_elite')::numeric else (rules->'normal'->>'l1')::numeric end;
  return query select l1,1,r1,round(p_fee*r1,4);
  if l2 is not null then
    return query select l2,2,(rules->'normal'->>'l2')::numeric, round(p_fee*(rules->'normal'->>'l2')::numeric,4);
    select referred_by into l3 from profiles where id=l2;
    if l3 is not null then return query select l3,3,(rules->'normal'->>'l3')::numeric, round(p_fee*(rules->'normal'->>'l3')::numeric,4); end if;
  end if;
end $$;

create or replace function referral_total(p_payer uuid,p_fee numeric) returns numeric language sql stable security definer set search_path=public as
$$ select coalesce(sum(amount),0) from referral_plan(p_payer,p_fee) $$;

create or replace function referral_record(p_tx uuid,p_payer uuid,p_fee numeric,p_cur text) returns void language plpgsql security definer set search_path=public as $$
declare r record;
begin
  for r in select * from referral_plan(p_payer,p_fee) where amount>0 loop
    insert into referral_commissions(tx_id,beneficiary_id,payer_id,level,rate,amount,currency) values(p_tx,r.beneficiary,p_payer,r.lvl,r.rate,r.amount,p_cur);
  end loop;
end $$;

create or replace function active_direct_count(p_uid uuid) returns int language sql stable security definer set search_path=public as $$
  select count(distinct rr.referee_id)::int from referral_relationships rr
  join ledger_transactions t on t.initiator_id=rr.referee_id and t.status='confirmee'
   and t.type in ('transfer','deposit','withdrawal','merchant_payment','airtime','bill','digital','card_load')
   and t.created_at>=date_trunc('month',now())
  where rr.referrer_id=p_uid $$;

create or replace function refresh_ambassador(p_uid uuid) returns void language plpgsql security definer set search_path=public as $$
declare n int; rules jsonb; amb boolean; el boolean; p profiles;
begin
  select * into p from profiles where id=p_uid; if not found then return; end if;
  select value into rules from application_settings where key='referral_rules';
  n := active_direct_count(p_uid);
  amb := p.is_ambassador or n>=(rules->>'ambassador_threshold')::int;
  el := n>(rules->>'elite_threshold')::int;
  insert into referral_monthly_statistics(user_id,month,active_direct) values(p_uid,to_char(now(),'YYYY-MM'),n)
    on conflict(user_id,month) do update set active_direct=excluded.active_direct;
  if amb is distinct from p.is_ambassador or el is distinct from p.is_elite then
    update profiles set is_ambassador=amb, is_elite=el where id=p_uid;
    insert into ambassador_status_history(user_id,is_ambassador,is_elite,active_direct) values(p_uid,amb,el,n);
    if amb then insert into user_roles(user_id,role) values(p_uid,'ambassador') on conflict do nothing; end if;
  end if;
end $$;

create or replace function referral_dashboard() returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); p profiles; rules jsonb; l1 int; l2 int; l3 int; n int; earn jsonb;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform refresh_ambassador(uid);
  select * into p from profiles where id=uid;
  select value into rules from application_settings where key='referral_rules';
  select count(*) into l1 from referral_relationships where referrer_id=uid;
  select count(*) into l2 from referral_relationships r2 join referral_relationships r1 on r1.referee_id=r2.referrer_id where r1.referrer_id=uid;
  select count(*) into l3 from referral_relationships r3 join referral_relationships r2 on r2.referee_id=r3.referrer_id join referral_relationships r1 on r1.referee_id=r2.referrer_id where r1.referrer_id=uid;
  n := active_direct_count(uid);
  select coalesce(jsonb_agg(jsonb_build_object('currency',currency,'status',status,'total',tot)),'[]') into earn from
    (select currency,status,sum(amount) tot from referral_commissions where beneficiary_id=uid group by 1,2) q;
  return jsonb_build_object('code',p.referral_code,'direct',l1,'level2',l2,'level3',l3,'total',l1+l2+l3,'active_direct',n,
    'is_ambassador',p.is_ambassador,'is_elite',p.is_elite,'ambassador_threshold',(rules->>'ambassador_threshold')::int,'elite_threshold',(rules->>'elite_threshold')::int,'earnings',earn);
end $$;

create or replace function claim_referral_earnings(p_currency text) returns numeric language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); tot numeric; v_tx uuid;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  perform 1 from referral_commissions where beneficiary_id=uid and status='disponible' and currency=p_currency for update;
  select coalesce(sum(amount),0) into tot from referral_commissions where beneficiary_id=uid and status='disponible' and currency=p_currency;
  tot := round(tot,2);
  if tot<=0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  v_tx := ledger_post('referral_payout',p_currency,tot,0,uid,null,'Gains de parrainage',null,'{}'::jsonb,
    jsonb_build_array(jsonb_build_object('account',sys_account('commissions',p_currency),'direction','debit','amount',tot),
                      jsonb_build_object('account',user_acc(uid,p_currency),'direction','credit','amount',tot)));
  update referral_commissions set status='versee', paid_tx_id=v_tx where beneficiary_id=uid and status='disponible' and currency=p_currency;
  return tot;
end $$;

create or replace function apply_ambassador(p_motivation text) returns void language sql security definer set search_path=public as
$$ insert into ambassador_applications(user_id,motivation) values(auth.uid(),p_motivation) $$;
create or replace function admin_review_ambassador(p_app uuid,p_approve boolean) returns void language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update ambassador_applications set status=case when p_approve then 'approuvee' else 'refusee' end where id=p_app returning user_id into u;
  if p_approve then update profiles set is_ambassador=true where id=u; insert into user_roles(user_id,role) values(u,'ambassador') on conflict do nothing; end if;
  insert into ambassador_status_history(user_id,is_ambassador,is_elite,active_direct) select id,is_ambassador,is_elite,0 from profiles where id=u;
  perform audit('ambassador_review','ambassador_applications',p_app::text,null,jsonb_build_object('approve',p_approve));
end $$;

-- ===== Cashback =====
create table if not exists cashback_campaigns(
  id uuid primary key default gen_random_uuid(), name text not null, category text not null default 'merchant_payment', merchant_id uuid references profiles(id),
  percent numeric(6,3) not null check (percent>0 and percent<=100), max_per_tx numeric(20,2), max_total numeric(20,2),
  starts_at timestamptz not null default now(), ends_at timestamptz, active boolean not null default true
);
create table if not exists cashback_transactions(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), campaign_id uuid references cashback_campaigns(id),
  source_tx uuid references ledger_transactions(id), amount numeric(20,4) not null, currency text not null,
  status text not null default 'creditee' check (status in ('creditee','reprise')), created_at timestamptz default now()
);
create or replace function apply_cashback(p_tx uuid,p_user uuid,p_merchant uuid,p_amount numeric,p_cur text) returns void language plpgsql security definer set search_path=public as $$
declare c record; v numeric; used numeric; v_ltx uuid;
begin
  for c in select * from cashback_campaigns where active and starts_at<=now() and (ends_at is null or ends_at>=now()) and category='merchant_payment' and (merchant_id is null or merchant_id=p_merchant) loop
    v := round(p_amount*c.percent/100,2);
    if c.max_per_tx is not null and v>c.max_per_tx then v:=c.max_per_tx; end if;
    if c.max_total is not null then
      select coalesce(sum(amount),0) into used from cashback_transactions where campaign_id=c.id and status='creditee';
      if used+v>c.max_total then v:=greatest(c.max_total-used,0); end if;
    end if;
    continue when v<=0;
    v_ltx := ledger_post('cashback',p_cur,v,0,p_user,null,'Cashback '||c.name,'cb:'||p_tx||':'||c.id,'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('cashback_pool',p_cur),'direction','debit','amount',v),
                        jsonb_build_object('account',user_acc(p_user,p_cur),'direction','credit','amount',v)));
    insert into cashback_transactions(user_id,campaign_id,source_tx,amount,currency) values(p_user,c.id,p_tx,v,p_cur);
    perform notify(p_user,'cashback','Cashback reçu',v||' '||p_cur||' — '||c.name);
  end loop;
end $$;

-- ===== Fidélité, missions, récompenses =====
create table if not exists loyalty_accounts(
  user_id uuid primary key references profiles(id) on delete cascade, points_total int not null default 0, points_available int not null default 0, level text not null default 'Bronze'
);
create table if not exists loyalty_entries(
  id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade, points int not null, reason text, source_tx uuid, created_at timestamptz default now()
);
create table if not exists reward_catalog(
  id uuid primary key default gen_random_uuid(), name text not null, description text, cost_points int not null check (cost_points>0),
  kind text not null check (kind in ('cash','voucher')), value_amount numeric(20,2), currency text, active boolean not null default true
);
create table if not exists user_rewards(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), reward_id uuid not null references reward_catalog(id), points_spent int not null, created_at timestamptz default now()
);
create table if not exists gamification_missions(
  id uuid primary key default gen_random_uuid(), code text unique not null, title text not null, description text, kind text not null check (kind in ('daily','monthly')),
  trigger_type text not null default 'any', target_count int not null default 1, reward_points int not null default 10, active boolean not null default true
);
create table if not exists user_missions(
  user_id uuid not null references profiles(id) on delete cascade, mission_id uuid not null references gamification_missions(id), period_key text not null,
  progress int not null default 0, completed boolean not null default false, claimed boolean not null default false, primary key(user_id,mission_id,period_key)
);

create or replace function award_points(p_uid uuid,p_pts int,p_reason text,p_tx uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  insert into loyalty_accounts(user_id) values(p_uid) on conflict do nothing;
  update loyalty_accounts set points_total=points_total+greatest(p_pts,0), points_available=points_available+p_pts where user_id=p_uid;
  update loyalty_accounts set level=case when points_total>=10000 then 'Platine' when points_total>=2000 then 'Or' when points_total>=500 then 'Argent' else 'Bronze' end where user_id=p_uid;
  insert into loyalty_entries(user_id,points,reason,source_tx) values(p_uid,p_pts,p_reason,p_tx);
end $$;

create or replace function bump_missions(p_uid uuid,p_type text) returns void language plpgsql security definer set search_path=public as $$
declare m record; k text;
begin
  for m in select * from gamification_missions where active and trigger_type in ('any',p_type) loop
    k := to_char(now(), case m.kind when 'daily' then 'YYYY-MM-DD' else 'YYYY-MM' end);
    insert into user_missions(user_id,mission_id,period_key,progress,completed) values(p_uid,m.id,k,1,m.target_count<=1)
      on conflict(user_id,mission_id,period_key) do update set progress=user_missions.progress+1, completed=(user_missions.progress+1)>=m.target_count;
  end loop;
end $$;

create or replace function claim_mission(p_mission uuid) returns int language plpgsql security definer set search_path=public as $$
declare m gamification_missions; k text; um user_missions;
begin
  select * into m from gamification_missions where id=p_mission;
  k := to_char(now(), case m.kind when 'daily' then 'YYYY-MM-DD' else 'YYYY-MM' end);
  select * into um from user_missions where user_id=auth.uid() and mission_id=p_mission and period_key=k for update;
  if not found or not um.completed or um.claimed then raise exception 'MISSION_NOT_CLAIMABLE'; end if;
  update user_missions set claimed=true where user_id=auth.uid() and mission_id=p_mission and period_key=k;
  perform award_points(auth.uid(),m.reward_points,'mission:'||m.code,null);
  return m.reward_points;
end $$;

create or replace function redeem_reward(p_reward uuid) returns void language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r reward_catalog; la loyalty_accounts;
begin
  select * into r from reward_catalog where id=p_reward and active;
  if not found then raise exception 'REWARD_NOT_FOUND'; end if;
  select * into la from loyalty_accounts where user_id=uid for update;
  if not found or la.points_available<r.cost_points then raise exception 'INSUFFICIENT_POINTS'; end if;
  perform award_points(uid,-r.cost_points,'reward:'||r.name,null);
  insert into user_rewards(user_id,reward_id,points_spent) values(uid,p_reward,r.cost_points);
  if r.kind='cash' then
    perform ledger_post('reward',r.currency,r.value_amount,0,uid,null,'Récompense: '||r.name,null,'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('cashback_pool',r.currency),'direction','debit','amount',r.value_amount),
                        jsonb_build_object('account',user_acc(uid,r.currency),'direction','credit','amount',r.value_amount)));
  end if;
end $$;

create or replace function leaderboard() returns table(rank bigint,display text,points int,level text,is_me boolean) language sql stable security definer set search_path=public as $$
  select row_number() over(order by l.points_total desc), coalesce(split_part(nullif(p.full_name,''),' ',1),'Membre')||' '||coalesce(left(nullif(split_part(p.full_name,' ',2),''),1)||'.',''),
         l.points_total, l.level, l.user_id=auth.uid()
  from loyalty_accounts l join profiles p on p.id=l.user_id where l.points_total>0 order by l.points_total desc limit 20 $$;

-- ===== Épargne (compartiment du portefeuille, pas un dépôt bancaire) =====
create table if not exists savings_goals(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, name text not null,
  target_amount numeric(20,2) not null check (target_amount>0), currency text not null, saved numeric(20,2) not null default 0 check (saved>=0),
  auto_percent numeric(6,3) not null default 0, auto_fixed numeric(20,2) not null default 0, target_date date,
  status text not null default 'actif' check (status in ('actif','atteint','clos')), created_at timestamptz default now()
);
create table if not exists savings_entries(
  id bigserial primary key, goal_id uuid not null references savings_goals(id) on delete cascade, user_id uuid not null, amount numeric(20,2) not null, kind text not null, created_at timestamptz default now()
);
create or replace function create_savings_goal(p_name text,p_target numeric,p_currency text,p_percent numeric,p_fixed numeric,p_date date) returns uuid language plpgsql security definer set search_path=public as $$
declare g uuid;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into savings_goals(user_id,name,target_amount,currency,auto_percent,auto_fixed,target_date) values(auth.uid(),p_name,p_target,p_currency,coalesce(p_percent,0),coalesce(p_fixed,0),p_date) returning id into g;
  return g;
end $$;
create or replace function move_to_goal(p_uid uuid,p_goal uuid,p_amount numeric,p_kind text) returns void language plpgsql security definer set search_path=public as $$
declare g savings_goals; acc uuid; v_avail numeric;
begin
  select * into g from savings_goals where id=p_goal and user_id=p_uid for update;
  if not found or g.status='clos' then raise exception 'GOAL_NOT_FOUND'; end if;
  acc := user_acc(p_uid,g.currency);
  perform 1 from ledger_accounts where id=acc for update;
  if p_amount>0 then
    select balance-reserved into v_avail from ledger_accounts where id=acc;
    if v_avail<p_amount then if p_kind='auto' then return; end if; raise exception 'INSUFFICIENT_FUNDS'; end if;
  else
    if g.saved < -p_amount then raise exception 'INSUFFICIENT_SAVINGS'; end if;
  end if;
  update ledger_accounts set reserved=reserved+p_amount where id=acc;
  update savings_goals set saved=saved+p_amount, status=case when saved+p_amount>=target_amount then 'atteint' else 'actif' end where id=p_goal;
  insert into savings_entries(goal_id,user_id,amount,kind) values(p_goal,p_uid,p_amount,p_kind);
end $$;
create or replace function deposit_to_goal(p_goal uuid,p_amount numeric) returns void language plpgsql security definer set search_path=public as $$
begin if p_amount<=0 then raise exception 'INVALID_AMOUNT'; end if; perform move_to_goal(auth.uid(),p_goal,p_amount,'manuel'); end $$;
create or replace function withdraw_from_goal(p_goal uuid,p_amount numeric) returns void language plpgsql security definer set search_path=public as $$
begin if p_amount<=0 then raise exception 'INVALID_AMOUNT'; end if; perform move_to_goal(auth.uid(),p_goal,-p_amount,'retrait'); end $$;
create or replace function apply_savings_rules(p_uid uuid,p_cur text,p_amount numeric,p_tx uuid) returns void language plpgsql security definer set search_path=public as $$
declare g record; v numeric;
begin
  for g in select * from savings_goals where user_id=p_uid and currency=p_cur and status='actif' and (auto_percent>0 or auto_fixed>0) loop
    v := least(round(p_amount*g.auto_percent/100,2)+g.auto_fixed, g.target_amount-g.saved);
    if v>0 then perform move_to_goal(p_uid,g.id,v,'auto'); end if;
  end loop;
end $$;

-- ===== Post-traitement après transaction financière =====
create or replace function after_financial_tx(p_tx uuid) returns void language plpgsql security definer set search_path=public as $$
declare t ledger_transactions; pts numeric; rate numeric; ref uuid;
begin
  select * into t from ledger_transactions where id=p_tx;
  if t.initiator_id is null then return; end if;
  if t.type in ('transfer','deposit','withdrawal','merchant_payment','airtime','bill','digital','card_load') then
    select (value->>t.currency)::numeric into rate from application_settings where key='points_rules';
    pts := floor(t.amount*coalesce(rate,0));
    if pts>0 then perform award_points(t.initiator_id,pts::int,'tx:'||t.type,p_tx); end if;
    perform bump_missions(t.initiator_id,t.type);
    select referred_by into ref from profiles where id=t.initiator_id;
    if ref is not null then perform refresh_ambassador(ref); end if;
  end if;
  if t.type='deposit' then perform apply_savings_rules(t.initiator_id,t.currency,t.amount-t.fee,p_tx);
  elsif t.type='transfer' and t.counterparty_id is not null then perform apply_savings_rules(t.counterparty_id,t.currency,t.amount,p_tx); end if;
end $$;
-- KATKOB 006 — cartes (sans données PCI), abonnements, entreprises
create table if not exists card_issuers(
  id uuid primary key default gen_random_uuid(), name text not null unique, state text not null default 'configuration_requise', created_at timestamptz default now()
);
create table if not exists cards(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), business_id uuid, issuer_id uuid references card_issuers(id),
  brand text not null check (brand in ('visa','mastercard')), last4 text, expiry_month int, expiry_year int, holder_name text, label text, currency text not null default 'USD',
  status text not null default 'demandee' check (status in ('demandee','active','suspendue','bloquee','fermee','refusee')),
  issuer_card_token text,  -- jeton fourni par l'émetteur; jamais de PAN/CVV ici
  daily_limit numeric(20,2), monthly_limit numeric(20,2), per_tx_limit numeric(20,2),
  controls jsonb not null default '{"online":true,"atm":true,"contactless":true}',
  created_at timestamptz not null default now()
);
create table if not exists card_limits(card_id uuid primary key references cards(id) on delete cascade, daily numeric(20,2), monthly numeric(20,2), per_tx numeric(20,2), updated_at timestamptz default now());
create table if not exists card_transactions(
  id uuid primary key default gen_random_uuid(), card_id uuid not null references cards(id), user_id uuid not null references profiles(id),
  merchant_name text not null, mcc text, amount numeric(20,2) not null, currency text not null,
  status text not null default 'autorisee' check (status in ('autorisee','refusee','annulee','remboursee')),
  is_recurring boolean not null default false, external_ref text unique, occurred_at timestamptz not null default now()
);
create table if not exists card_authorizations(id uuid primary key default gen_random_uuid(), card_id uuid references cards(id), external_ref text unique, amount numeric(20,2), currency text, merchant_name text, status text, created_at timestamptz default now());
create table if not exists card_events(id bigserial primary key, card_id uuid references cards(id), event text not null, payload jsonb, created_at timestamptz default now());
create table if not exists card_disputes(
  id uuid primary key default gen_random_uuid(), card_tx_id uuid not null references card_transactions(id), user_id uuid not null references profiles(id),
  reason text not null, status text not null default 'ouverte' check (status in ('ouverte','en_cours','acceptee','refusee')), created_at timestamptz default now()
);
create index if not exists ix_cardtx_user on card_transactions(user_id,occurred_at desc);
create or replace function open_card_dispute(p_card_tx uuid,p_reason text) returns uuid language plpgsql security definer set search_path=public as $$
declare d uuid;
begin
  if not exists(select 1 from card_transactions where id=p_card_tx and user_id=auth.uid()) then raise exception 'FORBIDDEN'; end if;
  insert into card_disputes(card_tx_id,user_id,reason) values(p_card_tx,auth.uid(),p_reason) returning id into d;
  perform create_ticket('Contestation de transaction carte','carte','Contestation ouverte: '||p_reason);
  return d;
end $$;

-- ===== Abonnements =====
create table if not exists recurring_merchants(id uuid primary key default gen_random_uuid(), name text unique not null, cancellation_url text, created_at timestamptz default now());
create table if not exists user_subscriptions(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, merchant_name text not null,
  amount numeric(20,2) not null, currency text not null,
  frequency text not null check (frequency in ('hebdomadaire','mensuel','trimestriel','annuel')),
  next_due date, last_seen date, status text not null default 'actif' check (status in ('actif','ignore','annulation_demandee','annule')),
  alert_days int not null default 3, price_cap numeric(20,2), created_at timestamptz default now(), unique(user_id,merchant_name,currency)
);
create table if not exists recurring_payment_events(id bigserial primary key, user_id uuid, merchant_name text, amount numeric, currency text, status text, created_at timestamptz default now());
create table if not exists subscription_alerts(id bigserial primary key, user_id uuid not null, subscription_id uuid references user_subscriptions(id) on delete cascade, kind text not null, message text, created_at timestamptz default now());
create table if not exists merchant_authorizations(id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), merchant_name text not null, token_ref text, status text default 'active', created_at timestamptz default now());

create or replace function detect_recurring() returns int language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r record; fr text; n int:=0; ex user_subscriptions;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  for r in
    select merchant_name, currency, count(*) c, avg(amount)::numeric(20,2) a, (array_agg(amount order by occurred_at desc))[1] last_amount, max(occurred_at)::date last_seen,
           (extract(epoch from (max(occurred_at)-min(occurred_at)))/86400.0/nullif(count(*)-1,0)) gap
    from card_transactions where user_id=uid and status='autorisee' group by merchant_name,currency
    having count(*)>=2 and (max(amount)-min(amount))<=0.15*avg(amount)
  loop
    fr := case when r.gap between 5 and 9 then 'hebdomadaire' when r.gap between 25 and 35 then 'mensuel' when r.gap between 85 and 95 then 'trimestriel' when r.gap between 350 and 380 then 'annuel' end;
    continue when fr is null;
    select * into ex from user_subscriptions where user_id=uid and merchant_name=r.merchant_name and currency=r.currency;
    if found and abs(ex.amount-r.last_amount)>0.01*ex.amount then
      insert into subscription_alerts(user_id,subscription_id,kind,message) values(uid,ex.id,'changement_montant',r.merchant_name||': '||ex.amount||' → '||r.last_amount);
      perform notify(uid,'subscription','Montant d''abonnement modifié',r.merchant_name||': '||ex.amount||' → '||r.last_amount);
    end if;
    insert into user_subscriptions(user_id,merchant_name,amount,currency,frequency,last_seen,next_due)
      values(uid,r.merchant_name,r.last_amount,r.currency,fr,r.last_seen,r.last_seen+round(r.gap)::int)
      on conflict(user_id,merchant_name,currency) do update set amount=excluded.amount, frequency=excluded.frequency, last_seen=excluded.last_seen, next_due=excluded.next_due;
    n:=n+1;
  end loop;
  return n;
end $$;
create or replace function update_subscription_alerts(p_sub uuid,p_days int,p_cap numeric) returns void language sql security definer set search_path=public as
$$ update user_subscriptions set alert_days=greatest(p_days,0), price_cap=p_cap where id=p_sub and user_id=auth.uid() $$;
create or replace function request_merchant_cancellation(p_sub uuid) returns void language plpgsql security definer set search_path=public as $$
declare s user_subscriptions;
begin
  select * into s from user_subscriptions where id=p_sub and user_id=auth.uid();
  if not found then raise exception 'FORBIDDEN'; end if;
  update user_subscriptions set status='annulation_demandee' where id=p_sub;
  perform create_ticket('Annulation d''abonnement: '||s.merchant_name,'abonnement','Demande d''aide pour annuler '||s.merchant_name||' ('||s.amount||' '||s.currency||'). Bloquer la carte n''annule pas l''abonnement chez le commerçant.');
end $$;
create or replace function notify_subscriptions_due() returns int language plpgsql security definer set search_path=public as $$
declare r record; n int:=0;
begin
  for r in select * from user_subscriptions where status='actif' and next_due is not null and next_due<=current_date+alert_days and next_due>=current_date loop
    if not exists(select 1 from subscription_alerts where subscription_id=r.id and kind='echeance' and created_at::date=current_date) then
      insert into subscription_alerts(user_id,subscription_id,kind,message) values(r.user_id,r.id,'echeance',r.merchant_name||' le '||r.next_due);
      perform notify(r.user_id,'subscription','Échéance proche',r.merchant_name||': '||r.amount||' '||r.currency||' le '||r.next_due); n:=n+1;
    end if;
  end loop; return n;
end $$;

-- ===== Entreprises =====
create table if not exists businesses(
  id uuid primary key default gen_random_uuid(), owner_id uuid not null references profiles(id), legal_name text not null, country text default 'HT', address text, legal_id text,
  status text not null default 'en_verification' check (status in ('en_verification','verifie','refuse','suspendu')), created_at timestamptz default now()
);
alter table ledger_accounts drop constraint if exists fk_acc_business;
alter table ledger_accounts add constraint fk_acc_business foreign key (business_id) references businesses(id);
alter table payment_requests drop constraint if exists fk_pr_business;
alter table payment_requests add constraint fk_pr_business foreign key (business_id) references businesses(id);
alter table cards drop constraint if exists fk_card_business;
alter table cards add constraint fk_card_business foreign key (business_id) references businesses(id);

create table if not exists business_roles(role text primary key, label text);
create table if not exists business_permissions(role text references business_roles(role), permission text, primary key(role,permission));
create table if not exists business_members(
  business_id uuid not null references businesses(id) on delete cascade, user_id uuid not null references profiles(id),
  role text not null references business_roles(role), active boolean not null default true, invited_by uuid, created_at timestamptz default now(), primary key(business_id,user_id)
);
create table if not exists business_cards(card_id uuid primary key references cards(id), business_id uuid not null references businesses(id), assigned_to uuid references profiles(id));
create table if not exists business_invoices(
  id uuid primary key default gen_random_uuid(), business_id uuid not null references businesses(id), number text, customer text, amount numeric(20,2) not null, currency text not null,
  due_date date, status text not null default 'emise' check (status in ('emise','payee','annulee')), payment_request_id uuid references payment_requests(id), created_at timestamptz default now()
);
create table if not exists bulk_payment_batches(
  id uuid primary key default gen_random_uuid(), business_id uuid not null references businesses(id), created_by uuid not null references profiles(id), approved_by uuid,
  title text, currency text not null, total numeric(20,2) not null default 0,
  status text not null default 'en_approbation' check (status in ('en_approbation','approuve','traite','partiel','annule')), created_at timestamptz default now()
);
create table if not exists bulk_payment_items(
  id uuid primary key default gen_random_uuid(), batch_id uuid not null references bulk_payment_batches(id) on delete cascade, recipient_input text not null, recipient_id uuid references profiles(id),
  amount numeric(20,2) not null, note text, status text not null default 'en_attente' check (status in ('en_attente','paye','echoue','invalide')), error text, ledger_tx_id uuid
);
create table if not exists api_keys_metadata(
  id uuid primary key default gen_random_uuid(), business_id uuid not null references businesses(id) on delete cascade, name text, key_prefix text not null, key_hash text not null unique,
  scopes text[] not null default '{payments:create,payments:read}', revoked boolean not null default false, last_used_at timestamptz, created_at timestamptz default now()
);
create table if not exists api_logs(id bigserial primary key, business_id uuid, key_id uuid, route text, status int, created_at timestamptz default now());

insert into business_roles(role,label) values('owner','Propriétaire'),('admin','Administrateur'),('accountant','Comptable'),('manager','Gestionnaire'),('employee','Collaborateur'),('viewer','Lecteur') on conflict do nothing;
insert into business_permissions(role,permission)
select r,p from (values
 ('owner','view'),('owner','invoice'),('owner','fund'),('owner','withdraw'),('owner','create_batch'),('owner','approve_batch'),('owner','process_batch'),('owner','manage_members'),('owner','manage_keys'),('owner','cards'),('owner','export'),
 ('admin','view'),('admin','invoice'),('admin','fund'),('admin','create_batch'),('admin','approve_batch'),('admin','process_batch'),('admin','manage_members'),('admin','manage_keys'),('admin','cards'),('admin','export'),
 ('accountant','view'),('accountant','invoice'),('accountant','approve_batch'),('accountant','export'),
 ('manager','view'),('manager','invoice'),('manager','create_batch'),('manager','cards'),
 ('employee','cards_own'),
 ('viewer','view')) as t(r,p) on conflict do nothing;

create or replace function is_business_member(p_biz uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from business_members where business_id=p_biz and user_id=auth.uid() and active) $$;
create or replace function has_business_perm(p_biz uuid,p_perm text) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from business_members m join business_permissions bp on bp.role=m.role where m.business_id=p_biz and m.user_id=auth.uid() and m.active and bp.permission=p_perm) $$;

create or replace function create_business(p_name text,p_country text,p_address text,p_legal_id text) returns uuid language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); b uuid;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if coalesce(trim(p_name),'')='' then raise exception 'NAME_REQUIRED'; end if;
  insert into businesses(owner_id,legal_name,country,address,legal_id) values(uid,p_name,p_country,p_address,p_legal_id) returning id into b;
  insert into business_members(business_id,user_id,role) values(b,uid,'owner');
  insert into ledger_accounts(kind,business_id,currency) values('business',b,'HTG'),('business',b,'USD');
  insert into user_roles(user_id,role) values(uid,'business') on conflict do nothing;
  return b;
end $$;
create or replace function admin_review_business(p_biz uuid,p_status text,p_note text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update businesses set status=p_status where id=p_biz;
  perform notify((select owner_id from businesses where id=p_biz),'business','Entreprise','Statut: '||p_status||coalesce(' — '||p_note,''));
  perform audit('business_review','businesses',p_biz::text,p_note,jsonb_build_object('status',p_status));
end $$;
create or replace function invite_business_member(p_biz uuid,p_email text,p_role text) returns void language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not has_business_perm(p_biz,'manage_members') then raise exception 'FORBIDDEN'; end if;
  if p_role='owner' then raise exception 'FORBIDDEN'; end if;
  select id into u from profiles where lower(email)=lower(trim(p_email));
  if u is null then raise exception 'RECIPIENT_NOT_FOUND'; end if;
  insert into business_members(business_id,user_id,role,invited_by) values(p_biz,u,p_role,auth.uid()) on conflict(business_id,user_id) do update set role=excluded.role, active=true;
  perform notify(u,'business','Invitation entreprise','Vous avez été ajouté à une entreprise avec le rôle '||p_role);
end $$;

create or replace function business_fund(p_biz uuid,p_amount numeric,p_currency text) returns uuid language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); a uuid; b uuid; v_avail numeric;
begin
  if not has_business_perm(p_biz,'fund') then raise exception 'FORBIDDEN'; end if;
  if p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  a := user_acc(uid,p_currency); select id into b from ledger_accounts where business_id=p_biz and currency=p_currency;
  perform 1 from ledger_accounts where id in (a,b) order by id for update;
  select balance-reserved into v_avail from ledger_accounts where id=a;
  if v_avail<p_amount then raise exception 'INSUFFICIENT_FUNDS'; end if;
  return ledger_post('business_fund',p_currency,p_amount,0,uid,null,'Approvisionnement entreprise',null,jsonb_build_object('business_id',p_biz),
    jsonb_build_array(jsonb_build_object('account',a,'direction','debit','amount',p_amount),jsonb_build_object('account',b,'direction','credit','amount',p_amount)));
end $$;
create or replace function business_withdraw(p_biz uuid,p_amount numeric,p_currency text) returns uuid language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); a uuid; b uuid; v_avail numeric;
begin
  if not has_business_perm(p_biz,'withdraw') then raise exception 'FORBIDDEN'; end if;
  if p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  a := user_acc(uid,p_currency); select id into b from ledger_accounts where business_id=p_biz and currency=p_currency;
  perform 1 from ledger_accounts where id in (a,b) order by id for update;
  select balance-reserved into v_avail from ledger_accounts where id=b;
  if v_avail<p_amount then raise exception 'INSUFFICIENT_FUNDS'; end if;
  return ledger_post('business_withdraw',p_currency,p_amount,0,uid,null,'Retrait entreprise',null,jsonb_build_object('business_id',p_biz),
    jsonb_build_array(jsonb_build_object('account',b,'direction','debit','amount',p_amount),jsonb_build_object('account',a,'direction','credit','amount',p_amount)));
end $$;

create or replace function create_business_payment_request(p_biz uuid,p_amount numeric,p_currency text,p_note text,p_customer text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare r payment_requests; inv uuid;
begin
  if not has_business_perm(p_biz,'invoice') then raise exception 'FORBIDDEN'; end if;
  if (select status from businesses where id=p_biz)<>'verifie' then raise exception 'BUSINESS_NOT_VERIFIED'; end if;
  if p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  insert into payment_requests(merchant_id,business_id,amount,currency,note) values((select owner_id from businesses where id=p_biz),p_biz,p_amount,p_currency,p_note) returning * into r;
  insert into business_invoices(business_id,number,customer,amount,currency,payment_request_id) values(p_biz,'INV-'||to_char(now(),'YYMMDD')||'-'||substr(r.code,3,4),p_customer,p_amount,p_currency,r.id);
  return jsonb_build_object('code',r.code,'amount',r.amount,'currency',r.currency);
end $$;

create or replace function create_bulk_batch(p_biz uuid,p_currency text,p_title text,p_items jsonb) returns uuid language plpgsql security definer set search_path=public as $$
declare b uuid; it jsonb; rid uuid; v text; tot numeric:=0; amt numeric;
begin
  if not has_business_perm(p_biz,'create_batch') then raise exception 'FORBIDDEN'; end if;
  if (select status from businesses where id=p_biz)<>'verifie' then raise exception 'BUSINESS_NOT_VERIFIED'; end if;
  insert into bulk_payment_batches(business_id,created_by,title,currency) values(p_biz,auth.uid(),p_title,p_currency) returning id into b;
  for it in select * from jsonb_array_elements(p_items) loop
    v := lower(trim(it->>'recipient')); amt := (it->>'amount')::numeric; rid := null;
    select id into rid from profiles where status='active' and (lower(email)=v or phone=trim(it->>'recipient') or lower(username)=v or id::text=v) limit 1;
    insert into bulk_payment_items(batch_id,recipient_input,recipient_id,amount,note,status,error)
      values(b,it->>'recipient',rid,amt,it->>'note',case when rid is null or amt<=0 then 'invalide' else 'en_attente' end,case when rid is null then 'Bénéficiaire introuvable' when amt<=0 then 'Montant invalide' end);
    if rid is not null and amt>0 then tot:=tot+amt; end if;
  end loop;
  update bulk_payment_batches set total=tot where id=b;
  return b;
end $$;
create or replace function approve_bulk_batch(p_batch uuid) returns void language plpgsql security definer set search_path=public as $$
declare bt bulk_payment_batches; approvers int;
begin
  select * into bt from bulk_payment_batches where id=p_batch for update;
  if not has_business_perm(bt.business_id,'approve_batch') then raise exception 'FORBIDDEN'; end if;
  if bt.status<>'en_approbation' then raise exception 'BATCH_STATE'; end if;
  select count(*) into approvers from business_members m join business_permissions bp on bp.role=m.role and bp.permission='approve_batch' where m.business_id=bt.business_id and m.active;
  if bt.created_by=auth.uid() and approvers>1 then raise exception 'SECOND_APPROVER_REQUIRED'; end if;
  update bulk_payment_batches set status='approuve', approved_by=auth.uid() where id=p_batch;
end $$;
create or replace function process_bulk_batch(p_batch uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare bt bulk_payment_batches; it record; bacc uuid; v_fee numeric; v_com numeric; v_tx uuid; ok int:=0; ko int:=0; v_avail numeric;
begin
  select * into bt from bulk_payment_batches where id=p_batch for update;
  if not has_business_perm(bt.business_id,'process_batch') then raise exception 'FORBIDDEN'; end if;
  if bt.status not in ('approuve','partiel') then raise exception 'BATCH_STATE'; end if;
  select id into bacc from ledger_accounts where business_id=bt.business_id and currency=bt.currency;
  for it in select * from bulk_payment_items where batch_id=p_batch and status in ('en_attente','echoue') loop
    begin
      perform 1 from ledger_accounts where id=bacc for update;
      v_fee := quote_fee('bulk_payment',it.amount,bt.currency);
      select balance-reserved into v_avail from ledger_accounts where id=bacc;
      if v_avail<it.amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
      v_com := referral_total((select owner_id from businesses where id=bt.business_id),v_fee);
      v_tx := ledger_post('bulk_payment',bt.currency,it.amount,v_fee,auth.uid(),it.recipient_id,coalesce(it.note,bt.title),'bulk:'||it.id,jsonb_build_object('batch',p_batch,'business_id',bt.business_id),
        jsonb_build_array(jsonb_build_object('account',bacc,'direction','debit','amount',it.amount+v_fee),jsonb_build_object('account',user_acc(it.recipient_id,bt.currency),'direction','credit','amount',it.amount)) || fee_entries(v_fee,v_com,bt.currency));
      update bulk_payment_items set status='paye', ledger_tx_id=v_tx, error=null where id=it.id;
      perform notify(it.recipient_id,'payment','Paiement reçu',it.amount||' '||bt.currency);
      ok:=ok+1;
    exception when others then
      update bulk_payment_items set status='echoue', error=sqlerrm where id=it.id; ko:=ko+1;
    end;
  end loop;
  update bulk_payment_batches set status=case when ko=0 then 'traite' else 'partiel' end where id=p_batch;
  return jsonb_build_object('paid',ok,'failed',ko);
end $$;

create or replace function create_business_api_key(p_biz uuid,p_name text) returns text language plpgsql security definer set search_path=public as $$
declare k text;
begin
  if not has_business_perm(p_biz,'manage_keys') then raise exception 'FORBIDDEN'; end if;
  k := 'ktk_live_'||encode(gen_random_bytes(24),'hex');
  insert into api_keys_metadata(business_id,name,key_prefix,key_hash) values(p_biz,p_name,left(k,13),encode(digest(k,'sha256'),'hex'));
  return k;  -- affichée une seule fois
end $$;
create or replace function revoke_business_api_key(p_key uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not has_business_perm((select business_id from api_keys_metadata where id=p_key),'manage_keys') then raise exception 'FORBIDDEN'; end if;
  update api_keys_metadata set revoked=true where id=p_key;
end $$;
-- Utilisées uniquement par l'Edge Function business-api (service_role)
create or replace function api_auth(p_key text) returns jsonb language plpgsql security definer set search_path=public as $$
declare k api_keys_metadata; cnt int;
begin
  select * into k from api_keys_metadata where key_hash=encode(digest(p_key,'sha256'),'hex') and not revoked;
  if not found then raise exception 'API_KEY_INVALID'; end if;
  select count(*) into cnt from api_logs where key_id=k.id and created_at>now()-interval '1 minute';
  if cnt>=120 then raise exception 'RATE_LIMIT'; end if;
  update api_keys_metadata set last_used_at=now() where id=k.id;
  return jsonb_build_object('key_id',k.id,'business_id',k.business_id);
end $$;
create or replace function api_create_payment(p_business uuid,p_key uuid,p_amount numeric,p_currency text,p_note text,p_ext text) returns jsonb language plpgsql security definer set search_path=public as $$
declare r payment_requests;
begin
  if (select status from businesses where id=p_business)<>'verifie' then raise exception 'BUSINESS_NOT_VERIFIED'; end if;
  if p_amount<=0 or p_amount<>round(p_amount,2) or p_currency not in ('HTG','USD') then raise exception 'INVALID_AMOUNT'; end if;
  insert into payment_requests(merchant_id,business_id,amount,currency,note,external_ref) values((select owner_id from businesses where id=p_business),p_business,p_amount,p_currency,p_note,p_ext) returning * into r;
  insert into api_logs(business_id,key_id,route,status) values(p_business,p_key,'POST /payments',201);
  return jsonb_build_object('code',r.code,'amount',r.amount,'currency',r.currency,'status',r.status,'external_ref',r.external_ref,'expires_at',r.expires_at);
end $$;
create or replace function api_get_payment(p_business uuid,p_key uuid,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare r payment_requests;
begin
  select * into r from payment_requests where code=upper(p_code) and business_id=p_business;
  insert into api_logs(business_id,key_id,route,status) values(p_business,p_key,'GET /payments',case when found then 200 else 404 end);
  if not found then raise exception 'NOT_FOUND'; end if;
  return jsonb_build_object('code',r.code,'amount',r.amount,'currency',r.currency,'status',r.status,'external_ref',r.external_ref);
end $$;
-- KATKOB 007 — notifications, support, administration, rapprochement
create table if not exists notifications(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade,
  type text not null, title text not null, body text, data jsonb default '{}', read boolean not null default false, created_at timestamptz not null default now()
);
create index if not exists ix_notif_user on notifications(user_id,created_at desc);
create table if not exists announcements(id uuid primary key default gen_random_uuid(), title text not null, body text, active boolean default true, created_at timestamptz default now());

create or replace function notify(p_uid uuid,p_type text,p_title text,p_body text) returns void language sql security definer set search_path=public as
$$ insert into notifications(user_id,type,title,body) values(p_uid,p_type,p_title,p_body) $$;
create or replace function mark_notifications_read() returns void language sql security definer set search_path=public as
$$ update notifications set read=true where user_id=auth.uid() and not read $$;

create table if not exists support_tickets(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, subject text not null, category text not null default 'general',
  priority text not null default 'normale' check (priority in ('basse','normale','haute','urgente')),
  status text not null default 'ouvert' check (status in ('ouvert','en_cours','en_attente_client','resolu','escalade')), created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists support_messages(
  id uuid primary key default gen_random_uuid(), ticket_id uuid not null references support_tickets(id) on delete cascade, sender_id uuid not null references profiles(id),
  body text, attachment_path text, is_staff boolean not null default false, created_at timestamptz not null default now()
);
create or replace function create_ticket(p_subject text,p_category text,p_body text) returns uuid language plpgsql security definer set search_path=public as $$
declare t uuid;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into support_tickets(user_id,subject,category) values(auth.uid(),p_subject,coalesce(p_category,'general')) returning id into t;
  insert into support_messages(ticket_id,sender_id,body) values(t,auth.uid(),p_body);
  return t;
end $$;
create or replace function add_ticket_message(p_ticket uuid,p_body text,p_attachment text default null) returns void language plpgsql security definer set search_path=public as $$
declare t support_tickets; st boolean:=is_staff();
begin
  select * into t from support_tickets where id=p_ticket;
  if not found or (t.user_id<>auth.uid() and not st) then raise exception 'FORBIDDEN'; end if;
  insert into support_messages(ticket_id,sender_id,body,attachment_path,is_staff) values(p_ticket,auth.uid(),p_body,p_attachment,st);
  update support_tickets set updated_at=now(), status=case when st then 'en_attente_client' else 'ouvert' end where id=p_ticket;
  if st then perform notify(t.user_id,'support','Réponse du support',t.subject); end if;
end $$;
create or replace function admin_set_ticket(p_ticket uuid,p_status text,p_priority text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_staff() then raise exception 'FORBIDDEN'; end if;
  update support_tickets set status=coalesce(p_status,status), priority=coalesce(p_priority,priority), updated_at=now() where id=p_ticket;
end $$;

create table if not exists reconciliations(
  id uuid primary key default gen_random_uuid(), run_by uuid, ok boolean not null, issues jsonb not null default '[]', created_at timestamptz default now()
);

create or replace function ledger_integrity_check() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare issues jsonb:='[]'; r record;
begin
  for r in select transaction_id, sum(case direction when 'debit' then amount else -amount end) d from ledger_entries group by 1 having sum(case direction when 'debit' then amount else -amount end)<>0 loop
    issues := issues || jsonb_build_object('issue','TX_UNBALANCED','tx',r.transaction_id,'diff',r.d);
  end loop;
  for r in select a.id, a.balance, coalesce(sum(case e.direction when 'credit' then e.amount else -e.amount end),0) s from ledger_accounts a left join ledger_entries e on e.account_id=a.id group by a.id having a.balance<>coalesce(sum(case e.direction when 'credit' then e.amount else -e.amount end),0) loop
    issues := issues || jsonb_build_object('issue','BALANCE_MISMATCH','account',r.id,'balance',r.balance,'entries',r.s);
  end loop;
  for r in select id from ledger_accounts where kind in ('user','business') and reserved<0 loop
    issues := issues || jsonb_build_object('issue','NEGATIVE_RESERVED','account',r.id);
  end loop;
  for r in select reference from deposit_requests where status in ('initiee','en_attente','en_traitement') and created_at<now()-interval '1 hour' loop
    issues := issues || jsonb_build_object('issue','DEPOSIT_STALE','reference',r.reference);
  end loop;
  for r in select reference from withdrawal_requests where status in ('en_attente','en_traitement') and created_at<now()-interval '1 hour' loop
    issues := issues || jsonb_build_object('issue','WITHDRAWAL_STALE','reference',r.reference);
  end loop;
  return issues;
end $$;

create or replace function admin_run_reconciliation() returns jsonb language plpgsql security definer set search_path=public as $$
declare i jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  i := ledger_integrity_check();
  insert into reconciliations(run_by,ok,issues) values(auth.uid(),jsonb_array_length(i)=0,i);
  perform audit('reconciliation','system',null,null,jsonb_build_object('issues',jsonb_array_length(i)));
  return i;
end $$;

create or replace function admin_dashboard() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'users',(select count(*) from profiles),
    'users_30d',(select count(*) from profiles where created_at>now()-interval '30 days'),
    'active_30d',(select count(distinct initiator_id) from ledger_transactions where created_at>now()-interval '30 days'),
    'kyc_pending',(select count(*) from user_kyc where status='en_cours'),
    'restricted',(select count(*) from profiles where status<>'active'),
    'businesses',(select count(*) from businesses),
    'businesses_pending',(select count(*) from businesses where status='en_verification'),
    'cards',(select count(*) from cards),
    'tickets_open',(select count(*) from support_tickets where status in ('ouvert','en_cours','escalade')),
    'pending_deposits',(select count(*) from deposit_requests where status in ('initiee','en_attente','en_traitement')),
    'pending_withdrawals',(select count(*) from withdrawal_requests where status in ('en_attente','en_traitement')),
    'volume_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from ledger_transactions where created_at>now()-interval '30 days' and type in ('transfer','deposit','withdrawal','merchant_payment') group by 1) q),
    'fees_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(fee) v from ledger_transactions where created_at>now()-interval '30 days' group by 1) q),
    'commissions_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from referral_commissions where created_at>now()-interval '30 days' and status<>'annulee' group by 1) q),
    'cashback_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from cashback_transactions where created_at>now()-interval '30 days' and status='creditee' group by 1) q)
  );
end $$;

create or replace function admin_users(p_search text,p_limit int default 30) returns setof profiles language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return query select * from profiles where p_search is null or p_search='' or lower(email) like '%'||lower(p_search)||'%' or phone like '%'||p_search||'%' or lower(full_name) like '%'||lower(p_search)||'%' order by created_at desc limit least(p_limit,100);
end $$;
create or replace function admin_set_user_status(p_user uuid,p_status text,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  update profiles set status=p_status, updated_at=now() where id=p_user;
  perform notify(p_user,'account','Statut du compte','Votre compte est maintenant: '||p_status);
  perform audit('user_status','profiles',p_user::text,p_reason,jsonb_build_object('status',p_status));
end $$;
create or replace function admin_set_fee(p_type text,p_currency text,p_percent numeric,p_fixed numeric,p_min numeric,p_max numeric,p_reason text) returns void language plpgsql security definer set search_path=public as $$
declare v int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select coalesce(max(version),0)+1 into v from fee_schedules where tx_type=p_type and currency is not distinct from p_currency;
  update fee_schedules set active=false where tx_type=p_type and currency is not distinct from p_currency and active;
  insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,max_fee,version,created_by,reason) values(p_type,p_currency,p_percent,p_fixed,p_min,p_max,v,auth.uid(),p_reason);
  perform audit('fee_change','fee_schedules',p_type||':'||coalesce(p_currency,'*'),p_reason,jsonb_build_object('percent',p_percent,'fixed',p_fixed,'version',v));
end $$;
create or replace function admin_set_module_state(p_module text,p_state text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_state not in ('operationnel','configuration_requise','indisponible') then raise exception 'INVALID_STATE'; end if;
  update application_settings set value=jsonb_set(value,array[p_module],to_jsonb(p_state)), updated_at=now() where key='modules_state';
  perform audit('module_state','application_settings',p_module,null,jsonb_build_object('state',p_state));
end $$;
create or replace function admin_pending_ops() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
   'deposits',(select coalesce(jsonb_agg(to_jsonb(d)),'[]') from (select reference,provider,amount,currency,status,created_at from deposit_requests where status in ('initiee','en_attente','en_traitement') order by created_at limit 50) d),
   'withdrawals',(select coalesce(jsonb_agg(to_jsonb(w)),'[]') from (select reference,provider,amount,currency,status,created_at from withdrawal_requests where status in ('en_attente','en_traitement') order by created_at limit 50) w),
   'orders',(select coalesce(jsonb_agg(to_jsonb(o)),'[]') from (select reference,kind,provider,amount,currency,status,created_at from service_orders where status in ('en_attente','en_traitement') order by created_at limit 50) o));
end $$;
-- KATKOB 008 — RLS, stockage privé, temps réel, privilèges
-- 1) Activer RLS partout + lecture admin
do $$ declare r record; begin
  for r in select tablename from pg_tables where schemaname='public' loop
    execute format('alter table public.%I enable row level security', r.tablename);
    execute format('drop policy if exists admin_select on public.%I', r.tablename);
    execute format('create policy admin_select on public.%I for select to authenticated using (is_admin())', r.tablename);
  end loop;
end $$;

-- 2) Politiques utilisateur (lecture seule; toute écriture financière passe par fonctions serveur)
create or replace function _pol(p_table text,p_name text,p_using text) returns void language plpgsql as $$
begin
  execute format('drop policy if exists %I on public.%I', p_name, p_table);
  execute format('create policy %I on public.%I for select to authenticated using (%s)', p_name, p_table, p_using);
end $$;

select _pol('profiles','own_select','id=auth.uid()');
select _pol('user_roles','own_select','user_id=auth.uid()');
select _pol('wallets','own_select','user_id=auth.uid()');
select _pol('ledger_accounts','own_select','owner_id=auth.uid() or (business_id is not null and is_business_member(business_id))');
select _pol('ledger_entries','own_select','account_id in (select id from ledger_accounts)');
select _pol('ledger_transactions','own_select','exists(select 1 from ledger_entries e where e.transaction_id=ledger_transactions.id)');
select _pol('deposit_requests','own_select','user_id=auth.uid()');
select _pol('withdrawal_requests','own_select','user_id=auth.uid()');
select _pol('mobile_money_accounts','own_select','user_id=auth.uid()');
select _pol('payment_requests','own_select','merchant_id=auth.uid() or paid_by=auth.uid() or (business_id is not null and is_business_member(business_id))');
select _pol('split_payments','own_select','organizer_id=auth.uid() or exists(select 1 from split_participants p where p.split_id=split_payments.id and p.user_id=auth.uid())');
select _pol('split_participants','own_select','user_id=auth.uid() or exists(select 1 from split_payments s where s.id=split_participants.split_id and s.organizer_id=auth.uid())');
select _pol('service_orders','own_select','user_id=auth.uid()');
select _pol('cards','own_select','user_id=auth.uid() or (business_id is not null and has_business_perm(business_id,''cards''))');
select _pol('card_limits','own_select','card_id in (select id from cards)');
select _pol('card_transactions','own_select','user_id=auth.uid()');
select _pol('card_authorizations','own_select','card_id in (select id from cards)');
select _pol('card_events','own_select','card_id in (select id from cards)');
select _pol('card_disputes','own_select','user_id=auth.uid()');
select _pol('user_subscriptions','own_select','user_id=auth.uid()');
select _pol('subscription_alerts','own_select','user_id=auth.uid()');
select _pol('merchant_authorizations','own_select','user_id=auth.uid()');
select _pol('recurring_payment_events','own_select','user_id=auth.uid()');
select _pol('referral_relationships','own_select','referrer_id=auth.uid() or referee_id=auth.uid()');
select _pol('referral_commissions','own_select','beneficiary_id=auth.uid()');
select _pol('referral_codes','own_select','user_id=auth.uid()');
select _pol('referral_monthly_statistics','own_select','user_id=auth.uid()');
select _pol('ambassador_applications','own_select','user_id=auth.uid()');
select _pol('ambassador_status_history','own_select','user_id=auth.uid()');
select _pol('cashback_transactions','own_select','user_id=auth.uid()');
select _pol('loyalty_accounts','own_select','user_id=auth.uid()');
select _pol('loyalty_entries','own_select','user_id=auth.uid()');
select _pol('user_rewards','own_select','user_id=auth.uid()');
select _pol('user_missions','own_select','user_id=auth.uid()');
select _pol('savings_goals','own_select','user_id=auth.uid()');
select _pol('savings_entries','own_select','user_id=auth.uid()');
select _pol('budgets','own_select','user_id=auth.uid()');
select _pol('notifications','own_select','user_id=auth.uid()');
select _pol('support_tickets','own_select','user_id=auth.uid() or is_staff()');
select _pol('support_messages','own_select','exists(select 1 from support_tickets t where t.id=support_messages.ticket_id and (t.user_id=auth.uid() or is_staff()))');
select _pol('user_kyc','own_select','user_id=auth.uid()');
select _pol('kyc_documents','own_select','user_id=auth.uid()');
select _pol('kyc_reviews','own_select','kyc_id in (select id from user_kyc)');
select _pol('user_devices','own_select','user_id=auth.uid()');
select _pol('security_events','own_select','user_id=auth.uid()');
-- entreprises
select _pol('businesses','member_select','is_business_member(id)');
select _pol('business_members','member_select','is_business_member(business_id)');
select _pol('business_cards','member_select','is_business_member(business_id)');
select _pol('business_invoices','member_select','is_business_member(business_id)');
select _pol('bulk_payment_batches','member_select','is_business_member(business_id)');
select _pol('bulk_payment_items','member_select','exists(select 1 from bulk_payment_batches b where b.id=bulk_payment_items.batch_id and is_business_member(b.business_id))');
select _pol('api_keys_metadata','member_select','has_business_perm(business_id,''manage_keys'')');
select _pol('api_logs','member_select','has_business_perm(business_id,''manage_keys'')');
-- catalogues et configuration lisibles par tout utilisateur connecté
select _pol('application_settings','read_all','true');
select _pol('fee_schedules','read_all','active');
select _pol('tx_limits','read_all','true');
select _pol('cashback_campaigns','read_all','active');
select _pol('reward_catalog','read_all','active');
select _pol('gamification_missions','read_all','active');
select _pol('digital_products','read_all','available');
select _pol('card_issuers','read_all','true');
select _pol('business_roles','read_all','true');
select _pol('business_permissions','read_all','true');
select _pol('announcements','read_all','active');
select _pol('payment_providers','read_all','true');
drop function _pol(text,text,text);

-- Mise à jour du profil: colonnes limitées
drop policy if exists own_update on profiles;
create policy own_update on profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

-- 3) Privilèges de table
revoke all on all tables in schema public from anon;
revoke insert, update, delete, truncate on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;
grant update(full_name,username,phone,address,birth_date,avatar_url,primary_currency,locale,country) on profiles to authenticated;
revoke select on all sequences in schema public from anon;

-- 4) Privilèges de fonctions: tout est interdit, puis liste blanche des RPC client
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;

do $$ declare f record; names text[] := array[
 'is_admin','is_staff','is_business_member','has_business_perm','quote_fee','resolve_recipient','attach_referral','submit_kyc','register_device','log_security_event',
 'transfer_funds','request_deposit','request_withdrawal','create_payment_request','lookup_payment_request','pay_payment_request','cancel_payment_request',
 'create_split','pay_split_share','cancel_split','create_service_order','set_budget','spending_stats',
 'referral_dashboard','claim_referral_earnings','apply_ambassador','claim_mission','redeem_reward','leaderboard',
 'create_savings_goal','deposit_to_goal','withdraw_from_goal','open_card_dispute','detect_recurring','update_subscription_alerts','request_merchant_cancellation',
 'create_business','invite_business_member','business_fund','business_withdraw','create_business_payment_request','create_bulk_batch','approve_bulk_batch','process_bulk_batch',
 'create_business_api_key','revoke_business_api_key','mark_notifications_read','create_ticket','add_ticket_message','admin_set_ticket',
 'admin_review_kyc','admin_review_business','admin_review_ambassador','admin_refund','admin_run_reconciliation','admin_dashboard','admin_users','admin_set_user_status','admin_set_fee','admin_set_module_state','admin_pending_ops'];
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(names) loop
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
-- la vue historique ne doit pas être lisible sans session
revoke all on v_my_transactions from anon;
grant select on v_my_transactions, wallet_balances to authenticated;

-- 5) Stockage privé
insert into storage.buckets(id,name,public) values('kyc','kyc',false),('support','support',false),('avatars','avatars',true) on conflict (id) do nothing;
drop policy if exists kyc_insert_own on storage.objects;
create policy kyc_insert_own on storage.objects for insert to authenticated with check (bucket_id='kyc' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists kyc_select_own on storage.objects;
create policy kyc_select_own on storage.objects for select to authenticated using (bucket_id='kyc' and ((storage.foldername(name))[1]=auth.uid()::text or is_admin()));
drop policy if exists support_insert_own on storage.objects;
create policy support_insert_own on storage.objects for insert to authenticated with check (bucket_id='support' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists support_select_own on storage.objects;
create policy support_select_own on storage.objects for select to authenticated using (bucket_id='support' and ((storage.foldername(name))[1]=auth.uid()::text or is_staff()));
drop policy if exists avatars_write_own on storage.objects;
create policy avatars_write_own on storage.objects for insert to authenticated with check (bucket_id='avatars' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists avatars_update_own on storage.objects;
create policy avatars_update_own on storage.objects for update to authenticated using (bucket_id='avatars' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists avatars_read on storage.objects;
create policy avatars_read on storage.objects for select using (bucket_id='avatars');

-- 6) Temps réel
do $$ begin
  begin alter publication supabase_realtime add table public.notifications; exception when others then null; end;
  begin alter publication supabase_realtime add table public.ledger_accounts; exception when others then null; end;
  begin alter publication supabase_realtime add table public.deposit_requests; exception when others then null; end;
end $$;

-- 7) Trigger de création de compte
drop trigger if exists on_auth_user_created on auth.users;
create or replace function handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
declare v_code text; v_ref uuid; c text;
begin
  insert into profiles(id,email,full_name,phone,referral_code,locale)
  values(new.id,new.email,coalesce(new.raw_user_meta_data->>'full_name',''),nullif(trim(new.raw_user_meta_data->>'phone'),''),gen_referral_code(),
         case when new.raw_user_meta_data->>'locale' in ('fr','ht','en') then new.raw_user_meta_data->>'locale' else 'fr' end);
  insert into user_roles(user_id,role) values(new.id,'user');
  foreach c in array array['HTG','USD'] loop perform create_wallet(new.id,c); end loop;
  insert into loyalty_accounts(user_id) values(new.id) on conflict do nothing;
  v_code := upper(nullif(trim(new.raw_user_meta_data->>'referral_code'),''));
  if v_code is not null then
    select id into v_ref from profiles where referral_code=v_code and id<>new.id;
    if v_ref is not null then
      update profiles set referred_by=v_ref where id=new.id;
      insert into referral_relationships(referrer_id,referee_id) values(v_ref,new.id) on conflict do nothing;
    end if;
  end if;
  perform notify(new.id,'account','Bienvenue sur KATKOB','Plus qu''un wallet. Complétez votre vérification d''identité pour débloquer plus de fonctions.');
  return new;
end $$;
revoke all on function handle_new_user() from public, anon, authenticated;
create trigger on_auth_user_created after insert on auth.users for each row execute function handle_new_user();
-- KATKOB 009 — configuration initiale (tarifs, plafonds, missions). TOUT est modifiable par l'admin et à valider avec vos partenaires.
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,max_fee,reason)
select v.a, v.b::text, v.c::numeric, v.d::numeric, v.e::numeric, v.f::numeric, v.g from (values
 ('transfer',null,0.5,0,0,null,'Frais de référence lancement (à valider)'),
 ('deposit',null,0,0,0,null,'Dépôt gratuit au lancement (à valider)'),
 ('withdrawal',null,1.5,0,0,null,'À valider'),
 ('merchant_payment',null,1.5,0,0,null,'À valider'),
 ('bulk_payment',null,0.5,0,0,null,'À valider'),
 ('service_airtime',null,0,0,0,null,'À valider'),
 ('service_bill',null,0,0,0,null,'À valider'),
 ('service_digital',null,0,0,0,null,'À valider'),
 ('service_card_load',null,1.0,0,0,null,'À valider')
) v(a,b,c,d,e,f,g)
where not exists(select 1 from fee_schedules);

insert into tx_limits(kyc_level,tx_type,currency,per_tx,per_day)
select l,t,c,
  case c when 'HTG' then (array[25000,100000,500000,2000000])[l+1] else (array[200,800,4000,15000])[l+1] end,
  case c when 'HTG' then (array[50000,250000,1000000,5000000])[l+1] else (array[400,2000,8000,40000])[l+1] end
from generate_series(0,3) l, unnest(array['transfer','deposit','withdrawal']) t, unnest(array['HTG','USD']) c
on conflict do nothing;

insert into gamification_missions(code,title,description,kind,trigger_type,target_count,reward_points) values
 ('daily_first_tx','Première opération du jour','Effectuez une opération financière confirmée','daily','any',1,10),
 ('daily_transfer','Envoyer de l''argent','Faites un transfert KATKOB','daily','transfer',1,15),
 ('monthly_5_tx','5 opérations ce mois-ci','Réalisez 5 opérations confirmées','monthly','any',5,60),
 ('monthly_merchant','Payer un marchand','Réglez un marchand KATKOB','monthly','merchant_payment',1,40)
on conflict (code) do nothing;

insert into reward_catalog(name,description,cost_points,kind,value_amount,currency) select * from (values
 ('Bonus 100 HTG','Crédité dans votre portefeuille HTG',500,'cash',100,'HTG'),
 ('Bonus 1 USD','Crédité dans votre portefeuille USD',500,'cash',1,'USD')) v(a,b,c,d,e,f)
where not exists(select 1 from reward_catalog);

-- Comptes système initiaux
select sys_account(k,c) from unnest(array['fees','commissions','provider_settlement','pending','cashback_pool','refunds','reserve']) k, unnest(array['HTG','USD']) c;

-- Contrôle final d'intégrité (doit retourner [])
select ledger_integrity_check();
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
  channel text not null check (channel in ('moncash','natcash')),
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
  if p_provider not in ('moncash','natcash') then raise exception 'PROVIDER_INVALID'; end if;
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
  if p_provider not in ('moncash','natcash') then raise exception 'PROVIDER_INVALID'; end if;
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
-- KATKOB 011 — masquer les prestataires, passerelle unique. À exécuter après 010 (sans danger si rejoué).

-- 1) Moyens de paiement visibles = MonCash / NatCash uniquement (aucun nom de prestataire en base)
alter table deposit_requests    drop constraint if exists deposit_requests_provider_check;
alter table withdrawal_requests drop constraint if exists withdrawal_requests_provider_check;
alter table fx_rates            drop constraint if exists fx_rates_channel_check;
alter table deposit_requests    add constraint deposit_requests_provider_check    check (provider in ('moncash','natcash'));
alter table withdrawal_requests add constraint withdrawal_requests_provider_check check (provider in ('moncash','natcash'));
alter table fx_rates            add constraint fx_rates_channel_check             check (channel in ('moncash','natcash'));

-- 2) États des modules: pas de clé nommant un prestataire
update application_settings set value = (select coalesce(jsonb_object_agg(k,v),'{}') from jsonb_each(value) e(k,v) where k in ('auth','wallet','transfers','payments','moncash','natcash','cards','kyc_provider','airtime','bills','digital','sms','push')) where key='modules_state';

-- 3) Table de santé des prestataires: libellés génériques, lisible par les administrateurs seulement
delete from payment_providers;
insert into payment_providers(provider,label) values
  ('gateway','Passerelle de paiement'),('card_issuer','Émetteur de cartes'),('kyc','Vérification d''identité'),('services','Services')
on conflict (provider) do update set label=excluded.label;
drop policy if exists read_all on payment_providers;
drop policy if exists read_all on card_issuers;
update provider_webhooks set provider='gateway' where provider not in ('gateway','card_issuer');
-- KATKOB 012 — intégration émetteur de cartes (USD virtuelle, une seule marque), KYC carte, réconciliation par solde.
-- À exécuter après 010 et 011.

-- 1) KYC carte (dossier complémentaire exigé par l'émetteur) — données personnelles: lecture par le titulaire uniquement
create table if not exists card_kyc_profiles(
  user_id uuid primary key references profiles(id) on delete cascade,
  id_type text check (id_type in ('national_id','passport','drivers_license','voters_card')),
  id_number text, line1 text, city text, state text, postal_code text,
  occupation text, employment_status text, account_purpose text, annual_salary text, expected_monthly_volume text, place_of_birth text,
  provider_status text not null default 'non_soumis' check (provider_status in ('non_soumis','en_cours','approuve','refuse')),
  provider_customer_id text, error text, submitted_at timestamptz, updated_at timestamptz not null default now()
);
alter table card_kyc_profiles enable row level security;
drop policy if exists own_select on card_kyc_profiles;  create policy own_select on card_kyc_profiles for select to authenticated using (user_id=auth.uid());
drop policy if exists admin_select on card_kyc_profiles; create policy admin_select on card_kyc_profiles for select to authenticated using (is_admin());
revoke all on card_kyc_profiles from anon; revoke insert,update,delete,truncate on card_kyc_profiles from authenticated; grant select on card_kyc_profiles to authenticated;

create or replace function save_card_kyc_profile(p_id_type text,p_id_number text,p_line1 text,p_city text,p_state text,p_postal text,p_occupation text,p_employment text,p_purpose text,p_salary text,p_volume text,p_birth_place text) returns void
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pf profiles;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into pf from profiles where id=uid;
  if pf.kyc_status<>'verifie' then raise exception 'KYC_REQUIRED'; end if;
  if pf.phone is null or pf.birth_date is null then raise exception 'PROFILE_INCOMPLETE'; end if;
  if exists(select 1 from card_kyc_profiles where user_id=uid and provider_status in ('en_cours','approuve')) then raise exception 'CARD_KYC_LOCKED'; end if;
  if coalesce(trim(p_id_number),'')='' or coalesce(trim(p_line1),'')='' or coalesce(trim(p_city),'')='' then raise exception 'INVALID_INPUT'; end if;
  insert into card_kyc_profiles(user_id,id_type,id_number,line1,city,state,postal_code,occupation,employment_status,account_purpose,annual_salary,expected_monthly_volume,place_of_birth,provider_status,error,updated_at)
  values(uid,p_id_type,trim(p_id_number),trim(p_line1),trim(p_city),trim(p_state),trim(p_postal),p_occupation,p_employment,p_purpose,p_salary,p_volume,p_birth_place,'non_soumis',null,now())
  on conflict(user_id) do update set id_type=excluded.id_type,id_number=excluded.id_number,line1=excluded.line1,city=excluded.city,state=excluded.state,postal_code=excluded.postal_code,
    occupation=excluded.occupation,employment_status=excluded.employment_status,account_purpose=excluded.account_purpose,annual_salary=excluded.annual_salary,
    expected_monthly_volume=excluded.expected_monthly_volume,place_of_birth=excluded.place_of_birth,provider_status='non_soumis',error=null,updated_at=now();
end $$;

create or replace function card_kyc_set_status(p_user uuid,p_status text,p_customer text,p_error text) returns void language plpgsql security definer set search_path=public as $$
begin
  update card_kyc_profiles set provider_status=p_status, provider_customer_id=coalesce(p_customer,provider_customer_id), error=p_error,
    submitted_at=case when p_status='en_cours' and submitted_at is null then now() else submitted_at end, updated_at=now() where user_id=p_user;
  if p_status='approuve' then perform notify(p_user,'card','Vérification carte approuvée','Vous pouvez maintenant créer votre carte.');
  elsif p_status='refuse' then perform notify(p_user,'card','Vérification carte refusée',coalesce(p_error,'Contactez l''assistance.')); end if;
end $$;

-- 2) Marques disponibles (une seule: celle réellement proposée par l'émetteur) + suivi de soumission
update application_settings set value = jsonb_set(value,'{available_brands}','["visa"]'::jsonb,true) where key='card_program';
alter table card_issuance_requests add column if not exists submitted boolean not null default false;
alter table card_issuance_requests add column if not exists card_provider_id text;
alter table card_transfers add column if not exists provider_balance_before numeric(20,2);

drop function if exists issuance_mark_submitted(text);
create or replace function issuance_mark_submitted(p_ref text) returns boolean language plpgsql security definer set search_path=public as $$
declare n int;
begin   -- verrou atomique: une seule soumission possible par demande
  update card_issuance_requests set submitted=true, status='creation_en_cours', updated_at=now() where reference=p_ref and not submitted and status='paiement_reserve';
  get diagnostics n = row_count;
  return n>0;
end $$;
create or replace function issuance_set_provider(p_ref text,p_provider_ref text,p_card text) returns void language sql security definer set search_path=public as
$$ update card_issuance_requests set provider_ref=coalesce(p_provider_ref,provider_ref), card_provider_id=coalesce(p_card,card_provider_id), updated_at=now() where reference=p_ref $$;
create or replace function card_find_pending_issuance(p_provider_ref text,p_card text,p_amount numeric) returns text language plpgsql security definer set search_path=public as $$
declare v text; n int;
begin
  select reference into v from card_issuance_requests where status in ('creation_en_cours') and submitted and (card_provider_id=p_card or (p_provider_ref is not null and provider_ref=p_provider_ref)) limit 1;
  if v is not null then return v; end if;
  select count(*) into n from card_issuance_requests where status='creation_en_cours' and submitted and card_provider_id is null and initial_funding=p_amount;
  if n=1 then select reference into v from card_issuance_requests where status='creation_en_cours' and submitted and card_provider_id is null and initial_funding=p_amount; return v; end if;
  return null;
end $$;

-- 3) Devis d'émission: marque disponible + KYC carte approuvé
create or replace function issuance_quote(p_brand text,p_kind text default 'virtual') returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pf profiles; v_ck text; prog jsonb; n_created int; ordn int; rk text; pr card_pricing; v_fund numeric; v_rev numeric; v_total numeric; v_avail numeric; reasons text[]:='{}'; v_pending text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_kind<>'virtual' then raise exception 'INVALID_CARD_TYPE'; end if;
  select * into pf from profiles where id=uid; prog := card_program();
  if not (coalesce(prog->'available_brands','["visa"]'::jsonb) ? p_brand) then raise exception 'BRAND_UNAVAILABLE'; end if;
  select provider_status into v_ck from card_kyc_profiles where user_id=uid;
  if pf.status<>'active' then reasons := reasons || 'ACCOUNT_RESTRICTED'; end if;
  if pf.kyc_status<>'verifie' or pf.kyc_level<1 then reasons := reasons || 'KYC_REQUIRED'; end if;
  if coalesce(v_ck,'non_soumis')<>'approuve' then reasons := reasons || 'CARD_KYC_REQUIRED'; end if;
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
    'pending_status',v_pending,'kyc_status',pf.kyc_status,'card_kyc_status',coalesce(v_ck,'non_soumis'));
end $$;

-- 4) Financement initial: seul le montant RÉELLEMENT présent sur la carte est confirmé, l'écart retourne au portefeuille
drop function if exists issuance_funding_confirmed(text,text);
create or replace function issuance_funding_confirmed(p_ref text,p_provider_ref text,p_amount numeric default null) returns void language plpgsql security definer set search_path=public as $$
declare r card_issuance_requests; acc uuid; v_tx uuid; v_amt numeric;
begin
  select * into r from card_issuance_requests where reference=p_ref for update;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  if r.status='financee' then return; end if;
  if r.status not in ('creee','financement_en_cours','financement_echoue') then raise exception 'REQUEST_STATE'; end if;
  v_amt := least(coalesce(p_amount,r.initial_funding),r.initial_funding);
  if v_amt<=0 then raise exception 'NOTHING_CONFIRMED'; end if;
  acc := user_acc(r.user_id,r.currency);
  perform 1 from ledger_accounts where id=acc for update;
  update ledger_accounts set reserved=reserved-r.initial_funding where id=acc;     -- libère toute la réservation
  v_tx := ledger_post('card_load',r.currency,v_amt,0,r.user_id,null,'Recharge initiale carte','cir:fund:'||r.reference,jsonb_build_object('request',r.reference,'card',r.card_id,'reserved',r.initial_funding),
    jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',v_amt),jsonb_build_object('account',sys_account('card_funds',r.currency),'direction','credit','amount',v_amt)));
  insert into card_issuance_payments(request_id,kind,amount,ledger_tx_id) values(r.id,'initial_funding',v_amt,v_tx);
  insert into card_initial_funding_transactions(request_id,card_id,amount,provider_ref) values(r.id,r.card_id,v_amt,p_provider_ref) on conflict do nothing;
  update cards set balance_confirmed=balance_confirmed+v_amt, balance_synced_at=now() where id=r.card_id;
  update balance_reservations set status='consumed' where ref_type='card_issuance' and ref_id=r.id;
  update card_issuance_requests set status='financee', updated_at=now() where id=r.id;
  perform notify(r.user_id,'card','Carte prête',v_amt||' '||r.currency||' confirmés sur votre carte.');
end $$;

-- 5) Réconciliation par solde (source de vérité = solde réel de la carte chez l'émetteur)
create or replace function card_reconcile_balance(p_card uuid,p_balance numeric) returns numeric language plpgsql security definer set search_path=public as $$
declare c cards; d numeric; v_tx uuid;
begin
  select * into c from cards where id=p_card for update;
  if not found then raise exception 'CARD_NOT_FOUND'; end if;
  if exists(select 1 from card_transfers where card_id=p_card and status in ('en_attente','en_traitement'))
     or exists(select 1 from card_issuance_requests where card_id=p_card and status in ('creee','financement_en_cours','financement_echoue')) then return null; end if;   -- opération en cours: on ne touche à rien
  d := round(p_balance-c.balance_confirmed,2);
  if d<0 then
    v_tx := ledger_post('card_spend',c.currency,-d,0,c.user_id,null,'Dépenses carte','cardsync:'||p_card||':'||floor(extract(epoch from now())/60),'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('card_funds',c.currency),'direction','debit','amount',-d),jsonb_build_object('account',sys_account('provider_settlement',c.currency),'direction','credit','amount',-d)));
  elsif d>0 then
    v_tx := ledger_post('card_credit',c.currency,d,0,c.user_id,null,'Crédit/remboursement carte','cardsync:'||p_card||':'||floor(extract(epoch from now())/60),'{}'::jsonb,
      jsonb_build_array(jsonb_build_object('account',sys_account('provider_settlement',c.currency),'direction','debit','amount',d),jsonb_build_object('account',sys_account('card_funds',c.currency),'direction','credit','amount',d)));
  end if;
  update cards set balance_confirmed=p_balance, balance_synced_at=now() where id=p_card;
  return d;
end $$;

create or replace function admin_fail_issuance(p_ref text,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  perform issuance_creation_failed(p_ref,p_reason);
  perform audit('fail_issuance','card_issuance_requests',p_ref,p_reason);
end $$;

-- 6) Privilèges
do $$ declare f record; svc text[] := array['card_kyc_set_status','issuance_mark_submitted','issuance_set_provider','card_find_pending_issuance','issuance_funding_confirmed','card_reconcile_balance'];
  usr text[] := array['save_card_kyc_profile','issuance_quote','admin_fail_issuance'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(svc||usr) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
select ledger_integrity_check();
-- KATKOB 013 — (1) vue d'historique sans « Security Definer », (2) frais par phase (lancement 6 mois puis tarif normal, automatique),
-- (3) date de lancement affichée, (4) réseau de filleuls par niveau. À exécuter après 012.

-- ===== 1) v_my_transactions: security_invoker + nom du correspondant via fonction restreinte =====
create or replace function display_name_of(p_id uuid) returns text language sql stable security definer set search_path=public as $$
  select case
    when p_id is null or auth.uid() is null or p_id=auth.uid() then null
    when exists(select 1 from ledger_transactions t where (t.initiator_id=auth.uid() and t.counterparty_id=p_id) or (t.counterparty_id=auth.uid() and t.initiator_id=p_id))
      then (select nullif(full_name,'') from profiles where id=p_id)
    else null end $$;

drop view if exists v_my_transactions;
create view v_my_transactions with (security_invoker=true) as
select t.id, t.type, t.status, t.reference, t.currency, t.amount, t.fee, t.note, t.created_at, t.metadata,
       e.direction, e.amount as net_amount,
       case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end as other_id,
       display_name_of(case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end) as other_name
from ledger_entries e
join ledger_accounts a on a.id=e.account_id and a.kind='user' and a.owner_id=auth.uid()
join ledger_transactions t on t.id=e.transaction_id;
revoke all on v_my_transactions from anon;
grant select on v_my_transactions to authenticated;

-- ===== 2) Frais par phase =====
alter table fee_schedules add column if not exists phase text check (phase in ('launch','normal'));

create or replace function launch_end_date() returns date language sql stable security definer set search_path=public as $$
  select ((select (value#>>'{}')::date from application_settings where key='launch_date')
          + make_interval(months=>(select (value#>>'{}')::int from application_settings where key='referral_launch_months')))::date $$;
create or replace function in_launch_phase() returns boolean language sql stable security definer set search_path=public as
$$ select now()::date < launch_end_date() $$;

create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric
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

-- Retrait: 0,5 % pendant la phase de lancement (6 mois), puis 1,5 % automatiquement
update fee_schedules set active=false where tx_type='withdrawal' and phase is null and active;
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,phase,reason)
  select 'withdrawal',null,0.5,0,0,'launch','Phase de lancement (6 premiers mois)' where not exists(select 1 from fee_schedules where tx_type='withdrawal' and phase='launch' and active);
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,phase,reason)
  select 'withdrawal',null,1.5,0,0,'normal','Tarif normal après la phase de lancement' where not exists(select 1 from fee_schedules where tx_type='withdrawal' and phase='normal' and active);

drop function if exists admin_set_fee(text,text,numeric,numeric,numeric,numeric,text);
create or replace function admin_set_fee(p_type text,p_currency text,p_percent numeric,p_fixed numeric,p_min numeric,p_max numeric,p_reason text,p_phase text default null) returns void
language plpgsql security definer set search_path=public as $$
declare v int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select coalesce(max(version),0)+1 into v from fee_schedules where tx_type=p_type and currency is not distinct from p_currency and phase is not distinct from p_phase;
  update fee_schedules set active=false where tx_type=p_type and currency is not distinct from p_currency and phase is not distinct from p_phase and active;
  insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,max_fee,phase,version,created_by,reason) values(p_type,p_currency,p_percent,p_fixed,p_min,p_max,p_phase,v,auth.uid(),p_reason);
  perform audit('fee_change','fee_schedules',p_type||':'||coalesce(p_currency,'*')||':'||coalesce(p_phase,'-'),p_reason,jsonb_build_object('percent',p_percent,'fixed',p_fixed,'version',v));
end $$;

-- ===== 3) Date de lancement affichée dans l'application =====
create or replace function fee_phase_info() returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object(
    'launch_date',(select value#>>'{}' from application_settings where key='launch_date'),
    'launch_end',launch_end_date(),
    'in_launch',in_launch_phase(),
    'withdrawal_launch',(select percent from fee_schedules where tx_type='withdrawal' and phase='launch' and active order by version desc limit 1),
    'withdrawal_normal',(select percent from fee_schedules where tx_type='withdrawal' and phase='normal' and active order by version desc limit 1)) $$;

create or replace function admin_set_launch_date(p_date date,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  update application_settings set value=to_jsonb(to_char(p_date,'YYYY-MM-DD')), updated_at=now() where key='launch_date';
  perform audit('launch_date','application_settings','launch_date',p_reason,jsonb_build_object('date',p_date));
end $$;

-- ===== 4) Réseau de filleuls (niveaux visibles = niveaux qui rapportent une commission) =====
create or replace function referral_is_active(p_uid uuid) returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from ledger_transactions t where t.initiator_id=p_uid and t.status='confirmee'
    and t.type in ('transfer','deposit','withdrawal','merchant_payment','airtime','bill','digital','card_load') and t.created_at>=date_trunc('month',now())) $$;

create or replace function my_referral_network() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare uid uuid:=auth.uid(); maxl int; res jsonb;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  maxl := case when in_launch_phase() then 1 else 3 end;
  with recursive tree(lvl,id) as (
    select 1, rr.referee_id from referral_relationships rr where rr.referrer_id=uid
    union all
    select t.lvl+1, rr.referee_id from tree t join referral_relationships rr on rr.referrer_id=t.id where t.lvl<maxl)
  select coalesce(jsonb_agg(jsonb_build_object(
      'level',t.lvl,'name',coalesce(nullif(p.full_name,''),'Membre KATKOB'),'avatar_url',p.avatar_url,'active',referral_is_active(t.id),'joined_at',p.created_at,
      'earned',(select coalesce(jsonb_object_agg(e.currency,e.s),'{}'::jsonb) from (select c.currency,sum(c.amount) s from referral_commissions c where c.beneficiary_id=uid and c.payer_id=t.id and c.status<>'annulee' group by c.currency) e)
    ) order by t.lvl, p.full_name),'[]'::jsonb) into res
  from tree t join profiles p on p.id=t.id;
  return jsonb_build_object('max_level',maxl,'members',res);
end $$;

-- ===== Privilèges =====
do $$ declare f record; svc text[] := array['referral_is_active','launch_end_date','in_launch_phase'];
  usr text[] := array['display_name_of','fee_phase_info','admin_set_fee','admin_set_launch_date','my_referral_network'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(svc||usr||array['quote_fee']) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) or f.proname='quote_fee' then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
select ledger_integrity_check();
-- KATKOB 014 — CORRECTIFS: (1) pgcrypto introuvable dans les fonctions (gen_random_bytes), (2) comptes sans profil,
-- (3) récursion des politiques « partage », (4) services en traitement assisté, (5) activation des modules.
-- À exécuter après 013 (peut être rejoué sans danger).

-- ===== 1) pgcrypto vit dans le schéma "extensions" sur Supabase: l'ajouter au search_path des fonctions =====
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.prokind='f' and exists(select 1 from unnest(coalesce(p.proconfig,'{}'::text[])) c where c='search_path=public') loop
    execute format('alter function %s set search_path = public, extensions', f.sig);
  end loop;
end $$;
alter function gen_referral_code() set search_path = public, extensions;

-- ===== 2) Création / réparation des profils =====
create or replace function create_profile_for(p_id uuid,p_email text,p_meta jsonb) returns void language plpgsql security definer set search_path=public, extensions as $$
declare v_phone text:=nullif(trim(p_meta->>'phone'),''); v_loc text:=case when p_meta->>'locale' in ('fr','ht','en') then p_meta->>'locale' else 'fr' end;
        v_code text; v_ref uuid; c text;
begin
  if exists(select 1 from profiles where id=p_id) then return; end if;
  begin
    insert into profiles(id,email,full_name,phone,referral_code,locale) values(p_id,p_email,coalesce(p_meta->>'full_name',''),v_phone,gen_referral_code(),v_loc);
  exception when unique_violation then
    insert into profiles(id,email,full_name,phone,referral_code,locale) values(p_id,p_email,coalesce(p_meta->>'full_name',''),null,gen_referral_code(),v_loc);
  end;
  insert into user_roles(user_id,role) values(p_id,'user') on conflict do nothing;
  foreach c in array array['HTG','USD'] loop perform create_wallet(p_id,c); end loop;
  insert into loyalty_accounts(user_id) values(p_id) on conflict do nothing;
  v_code := upper(nullif(trim(p_meta->>'referral_code'),''));
  if v_code is not null then
    select id into v_ref from profiles where referral_code=v_code and id<>p_id;
    if v_ref is not null then
      update profiles set referred_by=v_ref where id=p_id;
      insert into referral_relationships(referrer_id,referee_id) values(v_ref,p_id) on conflict do nothing;
    end if;
  end if;
  perform notify(p_id,'account','Bienvenue sur KATKOB','Plus qu''un wallet. Complétez votre vérification d''identité pour débloquer plus de fonctions.');
end $$;

create or replace function ensure_profile() returns uuid language plpgsql security definer set search_path=public, extensions as $$
declare u record;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if not exists(select 1 from profiles where id=auth.uid()) then
    select id,email,raw_user_meta_data into u from auth.users where id=auth.uid();
    perform create_profile_for(u.id,u.email,coalesce(u.raw_user_meta_data,'{}'::jsonb));
  end if;
  return auth.uid();
end $$;

-- le déclencheur d'inscription réutilise la même logique (robuste)
create or replace function handle_new_user() returns trigger language plpgsql security definer set search_path=public, extensions as $$
begin
  perform create_profile_for(new.id,new.email,coalesce(new.raw_user_meta_data,'{}'::jsonb));
  return new;
end $$;
revoke all on function handle_new_user() from public, anon, authenticated;

do $$ declare r record; begin   -- réparation immédiate des comptes existants sans profil
  for r in select id,email,raw_user_meta_data from auth.users u where not exists(select 1 from profiles p where p.id=u.id) loop
    perform create_profile_for(r.id,r.email,coalesce(r.raw_user_meta_data,'{}'::jsonb));
  end loop;
end $$;

-- ===== 3) Récursion infinie entre split_payments et split_participants =====
create or replace function is_split_organizer(p_split uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from split_payments where id=p_split and organizer_id=auth.uid()) $$;
create or replace function is_split_participant(p_split uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from split_participants where split_id=p_split and user_id=auth.uid()) $$;
drop policy if exists own_select on split_payments;
create policy own_select on split_payments for select to authenticated using (organizer_id=auth.uid() or is_split_participant(id));
drop policy if exists own_select on split_participants;
create policy own_select on split_participants for select to authenticated using (user_id=auth.uid() or is_split_organizer(split_id));
grant execute on function is_split_organizer(uuid), is_split_participant(uuid) to authenticated;

-- ===== 4) Recharges, factures, produits numériques: traitement assisté par l'équipe (sans API tierce) =====
create or replace function notify_admins_new_order() returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into notifications(user_id,type,title,body) select ur.user_id,'order','Nouvelle commande à traiter',new.kind||' · '||new.target||' · '||new.amount||' '||new.currency from user_roles ur where ur.role='admin';
  return new;
end $$;
drop trigger if exists trg_order_notify on service_orders;
create trigger trg_order_notify after insert on service_orders for each row execute function notify_admins_new_order();

create or replace function admin_fulfill_service_order(p_ref text,p_success boolean,p_note text) returns void language plpgsql security definer set search_path=public, extensions as $$
declare o service_orders;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select * into o from service_orders where reference=p_ref;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if o.status in ('confirmee','echouee','annulee') then raise exception 'ORDER_CLOSED'; end if;
  update service_orders set metadata = metadata || jsonb_build_object('delivery_note',coalesce(p_note,''),'handled_by',auth.uid()) where id=o.id;
  perform finalize_service_order(p_ref,p_success,'MANUEL-'||substr(p_ref,5),case when p_success then null else coalesce(p_note,'Commande refusée') end);
  if p_success then perform notify(o.user_id,o.kind,'Commande livrée',coalesce(nullif(trim(p_note),''),o.kind||' '||o.target||' livré')); end if;
  perform audit('fulfill_order','service_orders',p_ref,p_note,jsonb_build_object('success',p_success));
end $$;

create or replace function admin_upsert_product(p_id uuid,p_vendor text,p_name text,p_desc text,p_price numeric,p_currency text,p_available boolean) returns uuid language plpgsql security definer set search_path=public, extensions as $$
declare v uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_id is null then insert into digital_products(vendor,name,description,price,currency,available) values(p_vendor,p_name,p_desc,p_price,p_currency,p_available) returning id into v;
  else update digital_products set vendor=p_vendor,name=p_name,description=p_desc,price=p_price,currency=p_currency,available=p_available where id=p_id returning id into v; end if;
  perform audit('product','digital_products',v::text,p_name);
  return v;
end $$;

-- ===== 5) Activation des modules (MonCash, NatCash, Cartes, services assistés, vérification manuelle) =====
update application_settings set value = value || '{"moncash":"operationnel","natcash":"operationnel","cards":"operationnel","airtime":"operationnel","bills":"operationnel","digital":"operationnel","kyc_provider":"operationnel"}'::jsonb, updated_at=now() where key='modules_state';

-- ===== Privilèges =====
revoke all on function create_profile_for(uuid,text,jsonb) from public, anon, authenticated; grant execute on function create_profile_for(uuid,text,jsonb) to service_role;
revoke all on function ensure_profile() from public, anon, authenticated; grant execute on function ensure_profile() to authenticated, service_role;
revoke all on function admin_fulfill_service_order(text,boolean,text) from public, anon; grant execute on function admin_fulfill_service_order(text,boolean,text) to authenticated, service_role;
revoke all on function admin_upsert_product(uuid,text,text,text,numeric,text,boolean) from public, anon; grant execute on function admin_upsert_product(uuid,text,text,text,numeric,text,boolean) to authenticated, service_role;
revoke all on function notify_admins_new_order() from public, anon, authenticated;

select (select count(*) from auth.users) as comptes, (select count(*) from profiles) as profils, (select value from application_settings where key='modules_state') as modules;
-- KATKOB 015 — Centre de contrôle administrateur: accès protégé (rôle + code + session limitée), monitoring, finances,
-- utilisateurs, rôles, parrainage, contenu (logo, style par défaut, bannières, maintenance). À exécuter après 014.
-- AUCUN code ni e-mail n'est écrit ici: ils se saisissent via les fonctions d'amorçage (voir le guide privé).

-- ===== Tables =====
create table if not exists admin_allowlist(email text primary key, added_by uuid, created_at timestamptz not null default now());
create table if not exists admin_secrets(key text primary key, value text not null);
create table if not exists admin_sessions(user_id uuid primary key references profiles(id) on delete cascade, unlocked_until timestamptz not null);
create table if not exists admin_attempts(id bigserial primary key, user_id uuid, at timestamptz not null default now(), ok boolean not null);
alter table profiles add column if not exists last_seen_at timestamptz;
create table if not exists banners(
  id uuid primary key default gen_random_uuid(), title text not null, body text, cta_label text, cta_url text,
  style text not null default 'info' check (style in ('info','promo','success','warning')),
  placement text not null default 'home' check (placement in ('home','login','all')),
  platform text not null default 'all' check (platform in ('all','web','mobile')),
  active boolean not null default true, starts_at timestamptz, ends_at timestamptz, created_at timestamptz not null default now()
);
do $$ declare t text; begin
  foreach t in array array['admin_allowlist','admin_secrets','admin_sessions','admin_attempts','banners'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
drop policy if exists admin_select on banners; create policy admin_select on banners for select to authenticated using (is_admin());
grant select on banners to authenticated;

insert into application_settings(key,value,description) values
 ('branding','{"app_name":"KATKOB","tagline":"Plus qu''un wallet.","logo_url":"","default_style":"azur"}'::jsonb,'Identité visuelle'),
 ('maintenance','{"enabled":false,"message":"KATKOB est en maintenance. Revenez dans quelques instants."}'::jsonb,'Mode maintenance') on conflict (key) do nothing;
insert into storage.buckets(id,name,public) values('branding','branding',true) on conflict (id) do nothing;

-- ===== Accès administrateur: rôle + e-mail autorisé + code + session de 60 min =====
create or replace function is_admin_role() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role='admin') $$;
create or replace function is_admin() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role='admin') and exists(select 1 from admin_sessions where user_id=auth.uid() and unlocked_until>now()) $$;

create or replace function admin_unlock(p_code text) returns jsonb language plpgsql security definer set search_path=public, extensions as $$
declare uid uuid:=auth.uid(); fails int; h text; salt text; v_until timestamptz;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  select count(*) into fails from admin_attempts where user_id=uid and not ok and at>now()-interval '15 minutes';
  if fails>=5 then raise exception 'TOO_MANY_ATTEMPTS'; end if;
  if not is_admin_role() then insert into admin_attempts(user_id,ok) values(uid,false); raise exception 'FORBIDDEN'; end if;
  select value into h from admin_secrets where key='unlock_hash'; select value into salt from admin_secrets where key='unlock_salt';
  if h is null then raise exception 'CODE_NOT_SET'; end if;
  if encode(digest(salt||coalesce(p_code,''),'sha256'),'hex') is distinct from h then
    insert into admin_attempts(user_id,ok) values(uid,false); perform audit('admin_unlock_failed','admin',uid::text,null); raise exception 'INVALID_CODE';
  end if;
  insert into admin_attempts(user_id,ok) values(uid,true);
  v_until := now()+interval '60 minutes';
  insert into admin_sessions(user_id,unlocked_until) values(uid,v_until) on conflict(user_id) do update set unlocked_until=excluded.unlocked_until;
  perform audit('admin_unlock','admin',uid::text,null);
  return jsonb_build_object('unlocked',true,'until',v_until);
end $$;
create or replace function admin_lock() returns void language sql security definer set search_path=public as $$ delete from admin_sessions where user_id=auth.uid() $$;
create or replace function admin_status() returns jsonb language sql stable security definer set search_path=public as
$$ select jsonb_build_object('is_admin',is_admin_role(),'unlocked',is_admin(),'until',(select unlocked_until from admin_sessions where user_id=auth.uid())) $$;

-- amorçage (exécuté une fois dans le SQL Editor; non accessible aux utilisateurs)
create or replace function admin_bootstrap_code(p_code text) returns void language plpgsql security definer set search_path=public, extensions as $$
declare salt text:=encode(gen_random_bytes(16),'hex');
begin
  if length(coalesce(p_code,''))<6 then raise exception 'CODE_TOO_SHORT'; end if;
  insert into admin_secrets(key,value) values('unlock_salt',salt),('unlock_hash',encode(digest(salt||p_code,'sha256'),'hex'))
    on conflict(key) do update set value=excluded.value;
end $$;
create or replace function admin_bootstrap_allowlist(p_emails text[]) returns void language plpgsql security definer set search_path=public as $$
declare e text;
begin
  foreach e in array p_emails loop
    insert into admin_allowlist(email) values(lower(trim(e))) on conflict do nothing;
  end loop;
  insert into user_roles(user_id,role) select id,'admin' from profiles where lower(email) in (select lower(email) from admin_allowlist) on conflict do nothing;
end $$;
create or replace function grant_admin_if_allowed() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if exists(select 1 from admin_allowlist where lower(email)=lower(new.email)) then insert into user_roles(user_id,role) values(new.id,'admin') on conflict do nothing; end if;
  return new;
end $$;
drop trigger if exists trg_admin_allow on profiles;
create trigger trg_admin_allow after insert on profiles for each row execute function grant_admin_if_allowed();

create or replace function admin_change_code(p_old text,p_new text) returns void language plpgsql security definer set search_path=public, extensions as $$
declare h text; salt text; nsalt text:=encode(gen_random_bytes(16),'hex');
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select value into h from admin_secrets where key='unlock_hash'; select value into salt from admin_secrets where key='unlock_salt';
  if encode(digest(salt||coalesce(p_old,''),'sha256'),'hex') is distinct from h then raise exception 'INVALID_CODE'; end if;
  if length(coalesce(p_new,''))<8 then raise exception 'CODE_TOO_SHORT'; end if;
  update admin_secrets set value=nsalt where key='unlock_salt';
  update admin_secrets set value=encode(digest(nsalt||p_new,'sha256'),'hex') where key='unlock_hash';
  perform audit('admin_code_changed','admin',auth.uid()::text,null);
end $$;

-- ===== Rôles et administrateurs =====
create or replace function admin_set_role(p_user uuid,p_role text,p_grant boolean) returns void language plpgsql security definer set search_path=public as $$
declare em text;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_role not in ('user','merchant','business','ambassador','support','admin') then raise exception 'INVALID_ROLE'; end if;
  select email into em from profiles where id=p_user;
  if p_grant then
    insert into user_roles(user_id,role) values(p_user,p_role) on conflict do nothing;
    if p_role='admin' then insert into admin_allowlist(email,added_by) values(lower(em),auth.uid()) on conflict do nothing; end if;
  else
    if p_role='user' then raise exception 'INVALID_ROLE'; end if;
    if p_role='admin' then
      if (select count(*) from user_roles where role='admin')<=1 then raise exception 'LAST_ADMIN'; end if;
      delete from admin_allowlist where lower(email)=lower(em); delete from admin_sessions where user_id=p_user;
    end if;
    delete from user_roles where user_id=p_user and role=p_role;
  end if;
  perform audit('set_role','profiles',p_user::text,p_role||':'||p_grant);
end $$;
create or replace function admin_add_admin(p_email text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  insert into admin_allowlist(email,added_by) values(lower(trim(p_email)),auth.uid()) on conflict do nothing;
  insert into user_roles(user_id,role) select id,'admin' from profiles where lower(email)=lower(trim(p_email)) on conflict do nothing;
  perform audit('add_admin','admin_allowlist',lower(trim(p_email)),null);
end $$;
create or replace function admin_remove_admin(p_email text) returns void language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select id into u from profiles where lower(email)=lower(trim(p_email));
  if u is not null and exists(select 1 from user_roles where user_id=u and role='admin') and (select count(*) from user_roles where role='admin')<=1 then raise exception 'LAST_ADMIN'; end if;
  delete from admin_allowlist where lower(email)=lower(trim(p_email));
  if u is not null then delete from user_roles where user_id=u and role='admin'; delete from admin_sessions where user_id=u; end if;
  perform audit('remove_admin','admin_allowlist',lower(trim(p_email)),null);
end $$;
create or replace function admin_list_admins() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('email',a.email,'name',p.full_name,'avatar_url',p.avatar_url,'registered',p.id is not null,'has_role',exists(select 1 from user_roles r where r.user_id=p.id and r.role='admin')) order by a.created_at),'[]')
          from admin_allowlist a left join profiles p on lower(p.email)=lower(a.email));
end $$;

-- ===== Présence =====
create or replace function heartbeat() returns void language sql security definer set search_path=public as $$ update profiles set last_seen_at=now() where id=auth.uid() $$;

-- ===== Monitoring en temps réel =====
create or replace function admin_overview() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare r jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select jsonb_build_object(
    'users',(select count(*) from profiles),
    'new_today',(select count(*) from profiles where created_at>=date_trunc('day',now())),
    'new_7d',(select count(*) from profiles where created_at>now()-interval '7 days'),
    'online_now',(select count(*) from profiles where last_seen_at>now()-interval '5 minutes'),
    'active_24h',(select count(distinct initiator_id) from ledger_transactions where created_at>now()-interval '24 hours'),
    'active_7d',(select count(distinct initiator_id) from ledger_transactions where created_at>now()-interval '7 days'),
    'active_30d',(select count(distinct initiator_id) from ledger_transactions where created_at>now()-interval '30 days'),
    'inactive_30d',(select count(*) from profiles p where not exists(select 1 from ledger_transactions t where t.initiator_id=p.id and t.created_at>now()-interval '30 days')),
    'restricted',(select count(*) from profiles where status<>'active'),
    'kyc_pending',(select count(*) from user_kyc where status='en_cours'),
    'kyc_verified',(select count(*) from profiles where kyc_status='verifie'),
    'tx_24h',(select count(*) from ledger_transactions where created_at>now()-interval '24 hours' and type<>'fx_leg'),
    'pending_deposits',(select count(*) from deposit_requests where status in ('initiee','en_attente','en_traitement')),
    'pending_withdrawals',(select count(*) from withdrawal_requests where status in ('en_attente','en_traitement')),
    'pending_orders',(select count(*) from service_orders where status in ('en_attente','en_traitement')),
    'tickets_open',(select count(*) from support_tickets where status in ('ouvert','en_cours','escalade')),
    'cards_active',(select count(*) from cards where status='active'),
    'issuance_pending',(select count(*) from card_issuance_requests where status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financement_echoue')),
    'hourly',(select coalesce(jsonb_agg(jsonb_build_object('h',to_char(h,'HH24"h"'),'n',coalesce(c.n,0),'htg',coalesce(c.htg,0),'usd',coalesce(c.usd,0)) order by h),'[]'::jsonb)
              from generate_series(date_trunc('hour',now())-interval '23 hours',date_trunc('hour',now()),interval '1 hour') h
              left join (select date_trunc('hour',created_at) hh,count(*) n,sum(amount) filter (where currency='HTG') htg,sum(amount) filter (where currency='USD') usd
                         from ledger_transactions where created_at>now()-interval '24 hours' and type<>'fx_leg' group by 1) c on c.hh=h),
    'signups',(select coalesce(jsonb_agg(jsonb_build_object('d',to_char(d,'DD/MM'),'n',coalesce(c.n,0)) order by d),'[]'::jsonb)
               from generate_series(date_trunc('day',now())-interval '13 days',date_trunc('day',now()),interval '1 day') d
               left join (select date_trunc('day',created_at) dd,count(*) n from profiles where created_at>now()-interval '14 days' group by 1) c on c.dd=d),
    'by_type',(select coalesce(jsonb_agg(jsonb_build_object('type',type,'n',n)),'[]'::jsonb) from (select type,count(*) n from ledger_transactions where created_at>now()-interval '7 days' and type<>'fx_leg' group by 1 order by 2 desc limit 8) q),
    'feed',(select coalesce(jsonb_agg(jsonb_build_object('type',t.type,'amount',t.amount,'currency',t.currency,'fee',t.fee,'at',t.created_at,'who',coalesce(nullif(p.full_name,''),'—')) order by t.created_at desc),'[]'::jsonb)
            from (select * from ledger_transactions where type<>'fx_leg' order by created_at desc limit 15) t left join profiles p on p.id=t.initiator_id)
  ) into r;
  return r;
end $$;

-- ===== Finances (argent total, revenus bruts de KATKOB, fonds clients) =====
create or replace function admin_finance() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'by_currency',(select jsonb_object_agg(q.cur,to_jsonb(q)) from (
      select c.cur,
        (select coalesce(sum(balance),0) from ledger_accounts where kind in ('user','business') and currency=c.cur) as customer_funds,
        (select coalesce(sum(reserved),0) from ledger_accounts where kind in ('user','business') and currency=c.cur) as reserved,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='fees' and currency=c.cur) as net_revenue_account,
        (select coalesce(sum(fee),0) from ledger_transactions where currency=c.cur and fee>0) as gross_fees_all,
        (select coalesce(sum(fee),0) from ledger_transactions where currency=c.cur and fee>0 and created_at>=date_trunc('day',now())) as gross_fees_today,
        (select coalesce(sum(fee),0) from ledger_transactions where currency=c.cur and fee>0 and created_at>now()-interval '7 days') as gross_fees_7d,
        (select coalesce(sum(fee),0) from ledger_transactions where currency=c.cur and fee>0 and created_at>now()-interval '30 days') as gross_fees_30d,
        (select coalesce(sum(amount),0) from referral_commissions where currency=c.cur and status<>'annulee') as commissions_generated,
        (select coalesce(sum(amount),0) from referral_commissions where currency=c.cur and status='disponible') as commissions_unclaimed,
        (select coalesce(sum(amount),0) from referral_commissions where currency=c.cur and status='versee') as commissions_paid,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='card_funds' and currency=c.cur) as card_funds,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='provider_settlement' and currency=c.cur) as provider_settlement,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='fx' and currency=c.cur) as fx_position,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='cashback_pool' and currency=c.cur) as cashback_pool,
        (select coalesce(sum(balance),0) from ledger_accounts where kind='pending' and currency=c.cur) as escrow,
        (select coalesce(sum(amount),0) from ledger_transactions where currency=c.cur and created_at>now()-interval '30 days' and type in ('transfer','deposit','withdrawal','merchant_payment')) as volume_30d
      from (values ('HTG'),('USD')) c(cur)) q),
    'fees_by_type_30d',(select coalesce(jsonb_agg(jsonb_build_object('type',type,'currency',currency,'fees',f,'n',n)),'[]'::jsonb) from (
        select type,currency,sum(fee) f,count(*) n from ledger_transactions where created_at>now()-interval '30 days' and fee>0 group by 1,2 order by f desc limit 12) q),
    'cards',jsonb_build_object('active',(select count(*) from cards where status='active'),
        'creation_revenue_usd',(select coalesce(sum(amount),0) from ledger_transactions where type='card_creation_fee'),
        'provider_cost_est_usd',(select coalesce(sum(provider_cost),0) from card_issuance_requests where status in ('creee','financee','financement_echoue','financement_annule'))),
    'top_wallets',(select coalesce(jsonb_agg(jsonb_build_object('name',coalesce(nullif(p.full_name,''),p.email),'currency',a.currency,'balance',a.balance) order by a.balance desc),'[]'::jsonb)
        from (select * from ledger_accounts where kind='user' order by balance desc limit 10) a join profiles p on p.id=a.owner_id));
end $$;

-- ===== Utilisateurs =====
create or replace function admin_users_v2(p_search text,p_filter text,p_limit int default 30,p_offset int default 0) returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return (select coalesce(jsonb_agg(x),'[]'::jsonb) from (
    select jsonb_build_object('id',p.id,'name',p.full_name,'email',p.email,'phone',p.phone,'avatar_url',p.avatar_url,'status',p.status,'kyc_status',p.kyc_status,'kyc_level',p.kyc_level,
      'created_at',p.created_at,'last_seen',p.last_seen_at,'roles',(select coalesce(jsonb_agg(role),'[]'::jsonb) from user_roles where user_id=p.id),
      'active30',exists(select 1 from ledger_transactions t where t.initiator_id=p.id and t.created_at>now()-interval '30 days'),
      'balances',(select coalesce(jsonb_object_agg(a.currency,a.balance),'{}'::jsonb) from ledger_accounts a where a.owner_id=p.id and a.kind='user')) x
    from profiles p
    where (coalesce(p_search,'')='' or lower(p.email) like '%'||lower(p_search)||'%' or p.phone like '%'||p_search||'%' or lower(p.full_name) like '%'||lower(p_search)||'%' or p.referral_code=upper(p_search))
      and case coalesce(p_filter,'all')
        when 'active30' then exists(select 1 from ledger_transactions t where t.initiator_id=p.id and t.created_at>now()-interval '30 days')
        when 'inactive30' then not exists(select 1 from ledger_transactions t where t.initiator_id=p.id and t.created_at>now()-interval '30 days')
        when 'restricted' then p.status<>'active'
        when 'kyc_pending' then p.kyc_status='en_cours'
        when 'admins' then exists(select 1 from user_roles r where r.user_id=p.id and r.role='admin')
        when 'online' then p.last_seen_at>now()-interval '5 minutes'
        else true end
    order by p.created_at desc limit least(p_limit,100) offset greatest(p_offset,0)) s);
end $$;

create or replace function admin_user_detail(p_user uuid) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare p profiles;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select * into p from profiles where id=p_user; if not found then raise exception 'USER_NOT_FOUND'; end if;
  return jsonb_build_object('profile',to_jsonb(p),
    'roles',(select coalesce(jsonb_agg(role),'[]'::jsonb) from user_roles where user_id=p_user),
    'wallets',(select coalesce(jsonb_agg(jsonb_build_object('currency',a.currency,'balance',a.balance,'reserved',a.reserved,'available',a.balance-a.reserved)),'[]'::jsonb) from ledger_accounts a where a.owner_id=p_user and a.kind='user'),
    'recent_tx',(select coalesce(jsonb_agg(jsonb_build_object('type',t.type,'amount',t.amount,'currency',t.currency,'fee',t.fee,'status',t.status,'at',t.created_at,'ref',t.reference,'id',t.id) order by t.created_at desc),'[]'::jsonb)
                 from (select * from ledger_transactions where initiator_id=p_user or counterparty_id=p_user order by created_at desc limit 25) t),
    'totals',jsonb_build_object('tx_count',(select count(*) from ledger_transactions where initiator_id=p_user),'fees_paid',(select coalesce(jsonb_object_agg(currency,s),'{}'::jsonb) from (select currency,sum(fee) s from ledger_transactions where initiator_id=p_user group by 1) q)),
    'kyc',(select coalesce(jsonb_agg(jsonb_build_object('id',k.id,'doc_type',k.doc_type,'status',k.status,'submitted_at',k.submitted_at) order by k.submitted_at desc),'[]'::jsonb) from user_kyc k where k.user_id=p_user),
    'devices',(select coalesce(jsonb_agg(jsonb_build_object('label',device_label,'platform',platform,'last_seen',last_seen)),'[]'::jsonb) from user_devices where user_id=p_user),
    'events',(select coalesce(jsonb_agg(jsonb_build_object('event',event,'at',created_at) order by created_at desc),'[]'::jsonb) from (select * from security_events where user_id=p_user order by created_at desc limit 15) e),
    'referral',jsonb_build_object('sponsor',(select jsonb_build_object('name',s.full_name,'email',s.email) from profiles s where s.id=p.referred_by),
        'direct',(select count(*) from referral_relationships where referrer_id=p_user),
        'earned',(select coalesce(jsonb_object_agg(currency,s),'{}'::jsonb) from (select currency,sum(amount) s from referral_commissions where beneficiary_id=p_user and status<>'annulee' group by 1) q)),
    'cards',(select coalesce(jsonb_agg(jsonb_build_object('brand',brand,'last4',last4,'status',status,'balance',balance_confirmed)),'[]'::jsonb) from cards where user_id=p_user),
    'businesses',(select coalesce(jsonb_agg(jsonb_build_object('name',b.legal_name,'status',b.status)),'[]'::jsonb) from businesses b where b.owner_id=p_user),
    'tickets_open',(select count(*) from support_tickets where user_id=p_user and status<>'resolu'));
end $$;

create or replace function admin_edit_profile(p_user uuid,p_name text,p_phone text,p_kyc_level int,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  update profiles set full_name=coalesce(nullif(trim(p_name),''),full_name), phone=coalesce(nullif(trim(p_phone),''),phone), kyc_level=coalesce(p_kyc_level,kyc_level), updated_at=now() where id=p_user;
  perform audit('edit_profile','profiles',p_user::text,p_reason,jsonb_build_object('name',p_name,'phone',p_phone,'kyc_level',p_kyc_level));
end $$;
create or replace function admin_force_logout(p_user uuid,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  delete from auth.sessions where user_id=p_user;
  perform audit('force_logout','profiles',p_user::text,p_reason);
end $$;
create or replace function admin_set_ban(p_user uuid,p_banned boolean,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  if p_user=auth.uid() then raise exception 'FORBIDDEN'; end if;
  update auth.users set banned_until=case when p_banned then 'infinity'::timestamptz else null end where id=p_user;
  update profiles set status=case when p_banned then 'suspended' else 'active' end, updated_at=now() where id=p_user;
  if p_banned then delete from auth.sessions where user_id=p_user; end if;
  perform audit(case when p_banned then 'ban' else 'unban' end,'profiles',p_user::text,p_reason);
end $$;
create or replace function admin_broadcast(p_title text,p_body text,p_user uuid default null) returns int language plpgsql security definer set search_path=public as $$
declare n int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  insert into notifications(user_id,type,title,body) select id,'announcement',p_title,p_body from profiles where status='active' and (p_user is null or id=p_user);
  get diagnostics n=row_count;
  perform audit('broadcast','notifications',coalesce(p_user::text,'all'),p_title);
  return n;
end $$;

-- ===== Parrainage (vue d'ensemble) =====
create or replace function admin_referral_overview() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'rules',(select value from application_settings where key='referral_rules'),
    'launch_months',(select value from application_settings where key='referral_launch_months'),
    'in_launch',in_launch_phase(),'launch_end',launch_end_date(),
    'relationships',(select count(*) from referral_relationships),
    'referrers',(select count(distinct referrer_id) from referral_relationships),
    'ambassadors',(select count(*) from profiles where is_ambassador),'elites',(select count(*) from profiles where is_elite),
    'commissions',(select coalesce(jsonb_agg(jsonb_build_object('currency',currency,'status',status,'total',s,'n',n)),'[]'::jsonb) from (select currency,status,sum(amount) s,count(*) n from referral_commissions group by 1,2) q),
    'top',(select coalesce(jsonb_agg(jsonb_build_object('name',coalesce(nullif(p.full_name,''),p.email),'direct',q.direct,'earned',q.earned,'ambassador',p.is_ambassador,'elite',p.is_elite) order by q.direct desc),'[]'::jsonb)
           from (select r.referrer_id,count(*) direct,(select coalesce(sum(c.amount),0) from referral_commissions c where c.beneficiary_id=r.referrer_id and c.status<>'annulee') earned from referral_relationships r group by 1 order by 2 desc limit 10) q join profiles p on p.id=q.referrer_id));
end $$;

-- ===== Contenu: identité, bannières, maintenance, paramètres =====
create or replace function admin_set_setting(p_key text,p_value jsonb,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_key not in ('branding','maintenance','referral_rules','referral_launch_months','points_rules','official_channels','support_hours') then raise exception 'INVALID_SETTING'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  insert into application_settings(key,value) values(p_key,p_value) on conflict(key) do update set value=excluded.value, updated_at=now();
  perform audit('setting','application_settings',p_key,p_reason,jsonb_build_object('value',p_value));
end $$;
create or replace function admin_upsert_banner(p_id uuid,p_title text,p_body text,p_cta_label text,p_cta_url text,p_style text,p_placement text,p_platform text,p_active boolean,p_starts timestamptz,p_ends timestamptz) returns uuid language plpgsql security definer set search_path=public as $$
declare v uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_id is null then insert into banners(title,body,cta_label,cta_url,style,placement,platform,active,starts_at,ends_at) values(p_title,p_body,p_cta_label,p_cta_url,p_style,p_placement,p_platform,p_active,p_starts,p_ends) returning id into v;
  else update banners set title=p_title,body=p_body,cta_label=p_cta_label,cta_url=p_cta_url,style=p_style,placement=p_placement,platform=p_platform,active=p_active,starts_at=p_starts,ends_at=p_ends where id=p_id returning id into v; end if;
  perform audit('banner','banners',v::text,p_title);
  return v;
end $$;
create or replace function admin_delete_banner(p_id uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  delete from banners where id=p_id; perform audit('banner_delete','banners',p_id::text,null);
end $$;
-- lisible AVANT connexion (page de connexion): identité, maintenance et bannières actives
create or replace function public_branding() returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object(
    'branding',(select value from application_settings where key='branding'),
    'maintenance',(select value from application_settings where key='maintenance'),
    'banners',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'body',body,'cta_label',cta_label,'cta_url',cta_url,'style',style,'placement',placement,'platform',platform) order by created_at desc),'[]'::jsonb)
               from banners where active and (starts_at is null or starts_at<=now()) and (ends_at is null or ends_at>=now()))) $$;

drop policy if exists branding_write on storage.objects; create policy branding_write on storage.objects for insert to authenticated with check (bucket_id='branding' and is_admin());
drop policy if exists branding_update on storage.objects; create policy branding_update on storage.objects for update to authenticated using (bucket_id='branding' and is_admin());
drop policy if exists branding_read on storage.objects; create policy branding_read on storage.objects for select using (bucket_id='branding');

-- maintenance: bloque les opérations d'argent pour les non-administrateurs
create or replace function assert_active(p_uid uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from profiles where id=p_uid and status='active') then raise exception 'ACCOUNT_RESTRICTED'; end if;
  if coalesce((select (value->>'enabled')::boolean from application_settings where key='maintenance'),false)
     and not exists(select 1 from user_roles where user_id=p_uid and role='admin') then raise exception 'MAINTENANCE'; end if;
end $$;

-- ===== Privilèges =====
do $$ declare f record;
  usr text[] := array['admin_unlock','admin_lock','admin_status','admin_change_code','admin_set_role','admin_add_admin','admin_remove_admin','admin_list_admins','heartbeat','admin_overview','admin_finance','admin_users_v2','admin_user_detail','admin_edit_profile','admin_force_logout','admin_set_ban','admin_broadcast','admin_referral_overview','admin_set_setting','admin_upsert_banner','admin_delete_banner','is_admin_role'];
  svc text[] := array['admin_bootstrap_code','admin_bootstrap_allowlist','grant_admin_if_allowed','assert_active'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(usr||svc||array['public_branding','is_admin']) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) or f.proname='is_admin' then execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.proname='public_branding' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;
select 'OK 015' as resultat;
-- KATKOB 016 — (1) réconciliation AUTOMATIQUE chaque minute (pg_cron), (2) pipeline de commandes de services automatisé,
-- (3) produits numériques à livraison instantanée (stock KATKOB / vendeurs). À exécuter après 015.

-- ===== 1) Planificateur interne: appelle l'Edge Function process-pending chaque minute =====
do $$ begin create extension if not exists pg_cron with schema pg_catalog; exception when others then raise notice 'pg_cron: activez-le dans Database > Extensions puis relancez ce script'; end $$;
do $$ begin create extension if not exists pg_net with schema extensions; exception when others then raise notice 'pg_net: activez-le dans Database > Extensions puis relancez ce script'; end $$;

create or replace function run_process_pending() returns void language plpgsql security definer set search_path=public, extensions as $$
declare u text; k text;
begin
  select value into u from admin_secrets where key='functions_url';
  select value into k from admin_secrets where key='cron_secret';
  if u is null or k is null then return; end if;
  perform net.http_post(url := rtrim(u,'/')||'/process-pending', headers := jsonb_build_object('Content-Type','application/json','x-cron-secret',k), body := '{}'::jsonb, timeout_milliseconds := 25000);
end $$;
-- amorçage (SQL Editor, une fois): select admin_bootstrap_cron('https://REF.supabase.co/functions/v1','VOTRE_CRON_SECRET');
create or replace function admin_bootstrap_cron(p_functions_url text,p_secret text) returns void language plpgsql security definer set search_path=public, extensions as $$
begin
  insert into admin_secrets(key,value) values('functions_url',p_functions_url),('cron_secret',p_secret) on conflict(key) do update set value=excluded.value;
end $$;
do $$ begin
  perform cron.schedule('katkob-process-pending','* * * * *','select public.run_process_pending()');
exception when others then raise notice 'Planification non créée (pg_cron absent): %', sqlerrm; end $$;

-- ===== 2) Pipeline de commandes de services =====
alter table service_orders add column if not exists submitted boolean not null default false;
alter table service_orders add column if not exists provider_status text;
alter table service_orders add column if not exists attempts int not null default 0;
alter table service_orders add column if not exists updated_at timestamptz not null default now();

create or replace function service_order_mark_submitted(p_ref text) returns boolean language plpgsql security definer set search_path=public as $$
declare n int;
begin   -- verrou atomique: une seule soumission possible par commande (anti-doublon)
  update service_orders set submitted=true, status='en_traitement', attempts=attempts+1, updated_at=now() where reference=p_ref and not submitted and status in ('en_attente','en_traitement');
  get diagnostics n=row_count; return n>0;
end $$;
create or replace function service_order_reset(p_ref text) returns void language sql security definer set search_path=public as
$$ update service_orders set submitted=false, status='en_attente', updated_at=now() where reference=p_ref and status='en_traitement' $$;
create or replace function service_order_set_provider(p_ref text,p_provider_ref text,p_status text) returns void language sql security definer set search_path=public as
$$ update service_orders set provider_reference=coalesce(p_provider_ref,provider_reference), provider_status=coalesce(p_status,provider_status), updated_at=now() where reference=p_ref $$;

-- États des modules: recharges et factures exigent un fournisseur réel branché; produits numériques fonctionnent avec le stock KATKOB
update application_settings set value = value || '{"airtime":"configuration_requise","bills":"configuration_requise","digital":"operationnel"}'::jsonb, updated_at=now() where key='modules_state';

-- ===== 3) Produits numériques: stock, livraison instantanée, historique =====
alter table digital_products add column if not exists delivery_kind text not null default 'code' check (delivery_kind in ('code','file'));
alter table digital_products add column if not exists owner text not null default 'katkob' check (owner in ('katkob','vendor','supplier'));
alter table digital_products add column if not exists vendor_id uuid references profiles(id);
alter table digital_products add column if not exists commission_pct numeric(6,3) not null default 0;

create table if not exists digital_stock(
  id uuid primary key default gen_random_uuid(), product_id uuid not null references digital_products(id) on delete cascade,
  secret text, file_path text, status text not null default 'disponible' check (status in ('disponible','livre','retire')),
  delivered_to uuid references profiles(id), delivered_at timestamptz, created_at timestamptz not null default now(),
  check (secret is not null or file_path is not null)
);
create index if not exists ix_stock_avail on digital_stock(product_id,status,created_at);
create table if not exists digital_purchases(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), product_id uuid not null references digital_products(id),
  stock_id uuid unique references digital_stock(id), price numeric(20,2) not null, currency text not null, ledger_tx_id uuid,
  idempotency_key text unique, created_at timestamptz not null default now()
);
do $$ declare t text; begin
  foreach t in array array['digital_stock','digital_purchases'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('drop policy if exists admin_select on public.%I', t);
    execute format('create policy admin_select on public.%I for select to authenticated using (is_admin())', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
drop policy if exists own_select on digital_purchases; create policy own_select on digital_purchases for select to authenticated using (user_id=auth.uid());

insert into storage.buckets(id,name,public) values('digital','digital',false) on conflict (id) do nothing;
drop policy if exists digital_admin_write on storage.objects; create policy digital_admin_write on storage.objects for insert to authenticated with check (bucket_id='digital' and is_admin());
drop policy if exists digital_buyer_read on storage.objects;
create policy digital_buyer_read on storage.objects for select to authenticated using (bucket_id='digital' and (is_admin() or exists(
  select 1 from digital_stock s join digital_purchases p on p.stock_id=s.id where s.file_path=storage.objects.name and p.user_id=auth.uid())));

create or replace function digital_catalog() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'vendor',d.vendor,'description',d.description,'price',d.price,'currency',d.currency,'kind',d.delivery_kind,
    'stock',(select count(*) from digital_stock s where s.product_id=d.id and s.status='disponible')) order by d.name),'[]'::jsonb)
  from digital_products d where d.available $$;

-- Achat: débit, répartition et livraison dans UNE transaction; une unité de stock ne peut être livrée qu'une fois
create or replace function purchase_digital_product(p_product uuid,p_idem text) returns jsonb language plpgsql security definer set search_path=public, extensions as $$
declare uid uuid:=auth.uid(); pr digital_products; st digital_stock; acc uuid; vacc uuid; v_key text; v_fee numeric; v_tx uuid; pur digital_purchases; ent jsonb;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(p_idem,'')='' then raise exception 'IDEMPOTENCY_REQUIRED'; end if;
  perform assert_active(uid);
  v_key := uid::text||':'||p_idem;
  select * into pur from digital_purchases where idempotency_key=v_key;
  if found then return jsonb_build_object('purchase_id',pur.id,'replayed',true); end if;
  select * into pr from digital_products where id=p_product and available;
  if not found then raise exception 'PRODUCT_UNAVAILABLE'; end if;
  select * into st from digital_stock where product_id=p_product and status='disponible' order by created_at for update skip locked limit 1;
  if not found then raise exception 'OUT_OF_STOCK'; end if;
  acc := user_acc(uid,pr.currency);
  perform 1 from ledger_accounts where id=acc for update;
  if (select balance-reserved from ledger_accounts where id=acc)<pr.price then raise exception 'INSUFFICIENT_FUNDS'; end if;
  v_fee := case when pr.owner='vendor' and pr.vendor_id is not null then round(pr.price*pr.commission_pct/100,2) else pr.price end;
  ent := jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',pr.price));
  if v_fee>0 then ent := ent || jsonb_build_array(jsonb_build_object('account',sys_account('fees',pr.currency),'direction','credit','amount',v_fee)); end if;
  if pr.price-v_fee>0 then
    vacc := user_acc(pr.vendor_id,pr.currency);
    ent := ent || jsonb_build_array(jsonb_build_object('account',vacc,'direction','credit','amount',pr.price-v_fee));
  end if;
  v_tx := ledger_post('digital',pr.currency,pr.price,v_fee,uid,pr.vendor_id,'Produit numérique: '||pr.name,'dig:'||v_key,jsonb_build_object('product',pr.id),ent);
  update digital_stock set status='livre', delivered_to=uid, delivered_at=now() where id=st.id;
  insert into digital_purchases(user_id,product_id,stock_id,price,currency,ledger_tx_id,idempotency_key) values(uid,pr.id,st.id,pr.price,pr.currency,v_tx,v_key) returning * into pur;
  perform after_financial_tx(v_tx);
  perform notify(uid,'digital','Achat livré',pr.name);
  return jsonb_build_object('purchase_id',pur.id,'name',pr.name,'kind',pr.delivery_kind,'secret',st.secret,'file_path',st.file_path);
end $$;

create or replace function my_digital_purchases() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',d.name,'vendor',d.vendor,'kind',d.delivery_kind,'secret',s.secret,'file_path',s.file_path,'price',p.price,'currency',p.currency,'at',p.created_at) order by p.created_at desc),'[]'::jsonb)
  from digital_purchases p join digital_products d on d.id=p.product_id join digital_stock s on s.id=p.stock_id where p.user_id=auth.uid() $$;

create or replace function admin_add_stock(p_product uuid,p_secrets text[],p_files text[] default null) returns int language plpgsql security definer set search_path=public as $$
declare n int:=0; x text;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_secrets is not null then foreach x in array p_secrets loop if coalesce(trim(x),'')<>'' then insert into digital_stock(product_id,secret) values(p_product,trim(x)); n:=n+1; end if; end loop; end if;
  if p_files is not null then foreach x in array p_files loop if coalesce(trim(x),'')<>'' then insert into digital_stock(product_id,file_path) values(p_product,trim(x)); n:=n+1; end if; end loop; end if;
  perform audit('add_stock','digital_products',p_product::text,null,jsonb_build_object('count',n));
  return n;
end $$;
create or replace function admin_set_product_delivery(p_id uuid,p_kind text,p_owner text,p_vendor uuid,p_commission numeric) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update digital_products set delivery_kind=p_kind, owner=p_owner, vendor_id=p_vendor, commission_pct=coalesce(p_commission,0) where id=p_id;
  perform audit('product_delivery','digital_products',p_id::text,null);
end $$;
create or replace function admin_stock_overview() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'vendor',d.vendor,'description',d.description,'price',d.price,'currency',d.currency,'available',d.available,'kind',d.delivery_kind,'owner',d.owner,'commission',d.commission_pct,
     'stock',(select count(*) from digital_stock s where s.product_id=d.id and s.status='disponible'),'sold',(select count(*) from digital_stock s where s.product_id=d.id and s.status='livre')) order by d.name),'[]'::jsonb) from digital_products d);
end $$;

-- ===== 4) Partages (split) expirés: remboursement AUTOMATIQUE, sans intervention =====
create or replace function expire_open_splits() returns int language plpgsql security definer set search_path=public as $$
declare s record; p record; n int:=0;
begin
  for s in select * from split_payments where status='ouvert' and deadline<now() for update skip locked loop
    for p in select * from split_participants where split_id=s.id and paid and not refunded loop
      perform ledger_post('split_refund',s.currency,p.share,0,s.organizer_id,p.user_id,'Remboursement split: '||s.title,'splitref:'||p.id,'{}'::jsonb,
        jsonb_build_array(jsonb_build_object('account',sys_account('pending',s.currency),'direction','debit','amount',p.share),
                          jsonb_build_object('account',user_acc(p.user_id,s.currency),'direction','credit','amount',p.share)));
      update split_participants set refunded=true where id=p.id;
    end loop;
    update split_payments set status='annule' where id=s.id;
    perform notify(s.organizer_id,'split','Partage expiré',s.title||': délai dépassé, les parts payées ont été remboursées.');
    n:=n+1;
  end loop;
  return n;
end $$;

-- ===== Privilèges =====
do $$ declare f record;
  usr text[] := array['digital_catalog','purchase_digital_product','my_digital_purchases','admin_add_stock','admin_set_product_delivery','admin_stock_overview'];
  svc text[] := array['expire_open_splits','run_process_pending','admin_bootstrap_cron','service_order_mark_submitted','service_order_reset','service_order_set_provider'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(usr||svc) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
select 'OK 016' as resultat;
