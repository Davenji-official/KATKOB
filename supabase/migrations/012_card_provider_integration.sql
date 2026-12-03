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
