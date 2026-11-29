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
