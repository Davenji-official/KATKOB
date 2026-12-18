-- KATKOB — SQL COMPLET 018 à 024 (un seul copier-coller dans Supabase > SQL Editor).
-- Chaque partie est idempotente. Si vous avez déjà exécuté 018 à 023, la partie 024 suffit (mais tout relancer est sans risque).
-- En cas d'erreur, notez la partie (-- ===== PARTIE xxx =====) juste au-dessus et envoyez-moi le message.


-- ===================================================================================
-- ===== PARTIE 018_fix_issuance_quote_array.sql =====
-- ===================================================================================
-- KATKOB 018 — CORRECTIF DU VRAI BUG de issuance_quote ("22P02 malformed array literal").
-- Cause: `reasons := reasons || 'INSUFFICIENT_FUNDS'` (text[] || littéral non typé) fait lire PostgreSQL le littéral comme un TABLEAU
-- -> erreur 22P02 dès qu'UNE raison de blocage existe (KYC, solde...). Présent depuis 010/012 (et recopié dans 017).
-- Correction: array_append(reasons, '...'::text). À exécuter sur le projet utilisé par l'app. Idempotent.

create or replace function issuance_quote(p_brand text,p_kind text default 'virtual') returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pf profiles; v_ck text; prog jsonb; n_created int; ordn int; rk text; pr card_pricing; v_fund numeric; v_rev numeric; v_total numeric; v_avail numeric; reasons text[]:='{}'; v_pending text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_kind<>'virtual' then raise exception 'INVALID_CARD_TYPE'; end if;
  select * into pf from profiles where id=uid; prog := card_program();
  if not (coalesce(prog->'available_brands','["visa"]'::jsonb) ? p_brand) then raise exception 'BRAND_UNAVAILABLE'; end if;
  select provider_status into v_ck from card_kyc_profiles where user_id=uid;
  if pf.status<>'active' then reasons := array_append(reasons,'ACCOUNT_RESTRICTED'::text); end if;
  if pf.kyc_status<>'verifie' or pf.kyc_level<1 then reasons := array_append(reasons,'KYC_REQUIRED'::text); end if;
  if coalesce(v_ck,'non_soumis')<>'approuve' then reasons := array_append(reasons,'CARD_KYC_REQUIRED'::text); end if;
  if coalesce((prog->>'creation_enabled')::boolean,true) is not true then reasons := array_append(reasons,'CREATION_DISABLED'::text); end if;
  select count(*) into n_created from cards where user_id=uid and kind=p_kind and status not in ('demandee','refusee');
  if (select count(*) from cards where user_id=uid and status not in ('demandee','refusee'))>=coalesce((prog->>'max_cards_per_user')::int,5) then reasons := array_append(reasons,'CARD_LIMIT_REACHED'::text); end if;
  select status into v_pending from card_issuance_requests where user_id=uid and status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financement_echoue') order by created_at desc limit 1;
  if v_pending is not null then reasons := array_append(reasons,'REQUEST_IN_PROGRESS'::text); end if;
  ordn := n_created+1; rk := case ordn when 1 then 'first' when 2 then 'second' else 'additional' end;
  select * into pr from card_pricing where kind=p_kind and rank=rk and active and (brand=p_brand or brand is null) order by (brand is not null) desc, version desc limit 1;
  if not found then reasons := array_append(reasons,'NO_PRICING'::text); end if;
  select a.balance-a.reserved into v_avail from ledger_accounts a where a.id=user_acc(uid,'USD');
  v_fund := case when pr.id is not null and coalesce((prog->>'initial_funding_enabled')::boolean,true) then pr.initial_funding else 0 end;
  v_rev := case when pr.id is null then 0 else greatest(pr.creation_fee+pr.extra_fee-case when pr.funding_included then v_fund else 0 end,0) end;
  v_total := v_rev+v_fund;
  if pr.id is not null and coalesce(v_avail,0)<v_total then reasons := array_append(reasons,'INSUFFICIENT_FUNDS'::text); end if;
  return jsonb_build_object('eligible',coalesce(array_length(reasons,1),0)=0,'reasons',to_jsonb(reasons),'ordinal',ordn,'rank',rk,'brand',p_brand,'kind',p_kind,'currency','USD',
    'creation_fee',coalesce(pr.creation_fee,0),'extra_fee',coalesce(pr.extra_fee,0),'initial_funding',v_fund,'funding_included',coalesce(pr.funding_included,false),
    'revenue',v_rev,'total',v_total,'card_credit',v_fund,'wallet_balance',coalesce(v_avail,0),'wallet_after',coalesce(v_avail,0)-v_total,'missing',greatest(v_total-coalesce(v_avail,0),0),
    'pending_status',v_pending,'kyc_status',pf.kyc_status,'card_kyc_status',coalesce(v_ck,'non_soumis'),'kyc_level',pf.kyc_level);
end $$;

revoke all on function issuance_quote(text,text) from public, anon;
grant execute on function issuance_quote(text,text) to authenticated, service_role;


-- ===================================================================================
-- ===== PARTIE 019_sprint_usernames_convert_admin.sql =====
-- ===================================================================================
-- KATKOB 019 — Noms d'utilisateur uniques + suggestions, recherche de personnes, conversion HTG/USD,
-- notification de commission de parrainage, outils admin (dossier, clôture de compte).
-- À exécuter APRÈS 018. Idempotent.

-- =====================================================================================
-- 1) NOMS D'UTILISATEUR: disponibilité + suggestions + enregistrement unique
-- =====================================================================================
create or replace function username_check(p_name text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); n text:=lower(trim(coalesce(p_name,''))); v_taken boolean; v_mine boolean; base text; sugg text[]:='{}'; i int:=0; cand text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if n !~ '^[a-z0-9_.]{3,20}$' then
    return jsonb_build_object('available',false,'valid',false,'suggestions','[]'::jsonb);
  end if;
  v_mine := exists(select 1 from profiles where id=uid and lower(username)=n);
  v_taken := n in ('admin','administrator','katkob','support','root','system','help','info','security','ziiropay')
             or exists(select 1 from profiles where lower(username)=n and id<>uid);
  if not v_taken then
    return jsonb_build_object('available',true,'valid',true,'mine',v_mine,'suggestions','[]'::jsonb);
  end if;
  base := left(n,14);
  while coalesce(array_length(sugg,1),0)<5 and i<60 loop
    i := i+1;
    cand := case i%4
      when 0 then base||'_'||(10+floor(random()*90))::int::text
      when 1 then base||(100+floor(random()*900))::int::text
      when 2 then base||'.'||(10+floor(random()*90))::int::text
      else base||'_ht'||(floor(random()*9)+1)::int::text end;
    if cand ~ '^[a-z0-9_.]{3,20}$'
       and not exists(select 1 from profiles where lower(username)=cand)
       and not (cand = any(sugg)) then
      sugg := array_append(sugg, cand);
    end if;
  end loop;
  return jsonb_build_object('available',false,'valid',true,'mine',false,'suggestions',to_jsonb(sugg));
end $$;

create or replace function set_my_username(p_name text) returns text
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); n text:=lower(trim(coalesce(p_name,'')));
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if n='' then update profiles set username=null, updated_at=now() where id=uid; return null; end if;
  if n !~ '^[a-z0-9_.]{3,20}$' then raise exception 'USERNAME_INVALID'; end if;
  if n in ('admin','administrator','katkob','support','root','system','help','info','security','ziiropay') then raise exception 'USERNAME_TAKEN'; end if;
  begin
    update profiles set username=n, updated_at=now() where id=uid;
  exception when unique_violation then raise exception 'USERNAME_TAKEN';
  end;
  return n;
end $$;

-- =====================================================================================
-- 2) RECHERCHE DE PERSONNES (nom complet ou nom d'utilisateur) avec suggestions
--    Renvoie au plus 8 comptes actifs, sans e-mail ni téléphone. Minimum 2 caractères.
-- =====================================================================================
create or replace function search_users(p_q text) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare uid uuid:=auth.uid(); q text:=lower(trim(replace(coalesce(p_q,''),'%','')));
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if length(q)<2 then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(t.x) from (
    select jsonb_build_object('id',p.id,'name',p.full_name,'username',p.username,'avatar',p.avatar_url) as x
    from profiles p
    where p.status='active' and p.id<>uid
      and (lower(coalesce(p.full_name,'')) like '%'||q||'%' or lower(coalesce(p.username,'')) like q||'%')
    order by (lower(coalesce(p.username,''))=q) desc, (lower(coalesce(p.full_name,'')) like q||'%') desc, p.full_name
    limit 8) t),'[]'::jsonb);
end $$;

-- =====================================================================================
-- 3) NOTIFICATION DE COMMISSION DE PARRAINAGE
-- =====================================================================================
create or replace function trg_notify_referral_commission() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_payer text; v_type text; v_what text;
begin
  select coalesce(nullif(trim(full_name),''),'Un filleul') into v_payer from profiles where id=new.payer_id;
  select type into v_type from ledger_transactions where id=new.tx_id;
  v_what := case v_type
    when 'withdrawal' then 'un retrait' when 'deposit' then 'un dépôt' when 'transfer' then 'un transfert'
    when 'card_load' then 'une recharge de carte' when 'merchant_payment' then 'un paiement'
    else 'une opération' end;
  perform notify(new.beneficiary_id,'referral','Commission de parrainage',
    coalesce(v_payer,'Un filleul')||' a effectué '||v_what||'. Vous avez gagné '||to_char(new.amount,'FM999999990.00')||' '||new.currency||' de commission (niveau '||new.level::text||').');
  return new;
end $$;
drop trigger if exists trg_referral_commission_notify on referral_commissions;
create trigger trg_referral_commission_notify after insert on referral_commissions
  for each row execute function trg_notify_referral_commission();

-- =====================================================================================
-- 4) CONVERSION INTERNE HTG <-> USD (taux et commission modifiables par l'admin)
--    usd_to_htg: gourdes reçues pour 1 USD donné.  htg_to_usd: gourdes à payer pour 1 USD reçu.
-- =====================================================================================
insert into application_settings(key,value,description) values
 ('convert_rates','{"enabled":true,"usd_to_htg":130,"htg_to_usd":145}'::jsonb,
  'Conversion interne HTG/USD: usd_to_htg = HTG reçus pour 1 USD donné; htg_to_usd = HTG payés pour 1 USD reçu')
on conflict (key) do nothing;
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,reason)
select 'convert',null,0,0,0,'Commission de conversion HTG/USD (à configurer)'
where not exists(select 1 from fee_schedules where tx_type='convert');

create or replace function convert_quote(p_from text,p_amount numeric) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare cfg jsonb; v_to text; v_rate numeric; v_out numeric; v_fee numeric;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_from not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'INVALID_AMOUNT'; end if;
  select value into cfg from application_settings where key='convert_rates';
  if cfg is null or coalesce((cfg->>'enabled')::boolean,true)=false then raise exception 'CONVERT_DISABLED'; end if;
  v_to := case when p_from='USD' then 'HTG' else 'USD' end;
  if p_from='USD' then v_rate := (cfg->>'usd_to_htg')::numeric; v_out := round(p_amount*v_rate,2);
  else v_rate := (cfg->>'htg_to_usd')::numeric; v_out := round(p_amount/nullif(v_rate,0),2); end if;
  if v_rate is null or v_rate<=0 or v_out is null or v_out<=0 then raise exception 'CONVERT_UNAVAILABLE'; end if;
  v_fee := quote_fee('convert',p_amount,p_from);
  return jsonb_build_object('from',p_from,'to',v_to,'amount_from',p_amount,'rate',v_rate,'amount_to',v_out,'fee',v_fee,'total_debit',p_amount+v_fee);
end $$;

create or replace function convert_currency(p_from text,p_amount numeric,p_idem text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); q jsonb; v_to text; v_out numeric; v_fee numeric; sf uuid; st uuid; rf uuid; rt uuid; v_avail numeric; v_key text; v_tx1 uuid; v_tx2 uuid;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  v_key := case when p_idem is null then null else uid::text||':cv:'||p_idem end;
  if v_key is not null then
    select id into v_tx1 from ledger_transactions where idempotency_key=v_key||':a';
    if found then return jsonb_build_object('ok',true,'tx',v_tx1,'replayed',true); end if;
  end if;
  q := convert_quote(p_from,p_amount);
  v_to := q->>'to'; v_out := (q->>'amount_to')::numeric; v_fee := (q->>'fee')::numeric;
  perform enforce_limits(uid,'convert',p_amount,p_from);
  sf := user_acc(uid,p_from); st := user_acc(uid,v_to);
  if sf is null or st is null then raise exception 'WALLET_NOT_FOUND'; end if;
  rf := sys_account('reserve',p_from); rt := sys_account('reserve',v_to);
  perform 1 from ledger_accounts where id in (sf,st,rf,rt) order by id for update;
  select balance-reserved into v_avail from ledger_accounts where id=sf;
  if v_avail < p_amount+v_fee then raise exception 'INSUFFICIENT_FUNDS'; end if;
  -- Jambe 1: monnaie donnée (le client paie le montant + la commission)
  v_tx1 := ledger_post('convert_out',p_from,p_amount,v_fee,uid,null,'Conversion '||p_from||' vers '||v_to,
    case when v_key is null then null else v_key||':a' end,
    jsonb_build_object('to',v_to,'rate',q->'rate','amount_to',v_out),
    jsonb_build_array(jsonb_build_object('account',sf,'direction','debit','amount',p_amount+v_fee),
                      jsonb_build_object('account',rf,'direction','credit','amount',p_amount)) || fee_entries(v_fee,0,p_from));
  -- Jambe 2: monnaie reçue (prélevée sur la réserve de change de la plateforme)
  v_tx2 := ledger_post('convert_in',v_to,v_out,0,uid,null,'Conversion '||p_from||' vers '||v_to,
    case when v_key is null then null else v_key||':b' end,
    jsonb_build_object('from',p_from,'rate',q->'rate','amount_from',p_amount),
    jsonb_build_array(jsonb_build_object('account',rt,'direction','debit','amount',v_out),
                      jsonb_build_object('account',st,'direction','credit','amount',v_out)));
  perform notify(uid,'convert','Conversion effectuée',p_amount::text||' '||p_from||' convertis en '||v_out::text||' '||v_to);
  return jsonb_build_object('ok',true,'tx',v_tx1,'tx_in',v_tx2,'from',p_from,'to',v_to,'amount_from',p_amount,'amount_to',v_out,'fee',v_fee,'rate',q->'rate');
end $$;

revoke all on function username_check(text), set_my_username(text), search_users(text), convert_quote(text,numeric), convert_currency(text,numeric,text) from public, anon;
grant execute on function username_check(text), set_my_username(text), search_users(text), convert_quote(text,numeric), convert_currency(text,numeric,text) to authenticated, service_role;

-- =====================================================================================
-- 5) OUTILS ADMIN: journal, clôture de compte, dossier complet imprimable
-- =====================================================================================
create or replace function admin_log_action(p_action text,p_target uuid,p_reason text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  perform audit(p_action,'profiles',p_target::text,coalesce(p_reason,''));
end $$;

create or replace function admin_close_account(p_user uuid,p_reason text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  if p_user=auth.uid() then raise exception 'FORBIDDEN'; end if;
  if exists(select 1 from ledger_accounts a where a.owner_id=p_user and a.kind='user' and (a.balance<>0 or a.reserved<>0)) then
    raise exception 'BALANCE_NOT_ZERO';
  end if;
  update auth.users set banned_until='infinity'::timestamptz where id=p_user;
  update profiles set status='closed', updated_at=now() where id=p_user;
  delete from auth.sessions where user_id=p_user;
  perform notify(p_user,'account','Compte clôturé','Votre compte KATKOB a été clôturé.');
  perform audit('close_account','profiles',p_user::text,p_reason);
end $$;

create table if not exists admin_dossier_tokens(
  token text primary key, user_id uuid not null, admin_id uuid not null,
  expires_at timestamptz not null, used boolean not null default false, created_at timestamptz not null default now());
alter table admin_dossier_tokens enable row level security;
revoke all on admin_dossier_tokens from anon, authenticated;

create or replace function admin_dossier_token(p_user uuid) returns text
language plpgsql security definer set search_path=public as $$
declare v text;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if not exists(select 1 from profiles where id=p_user) then raise exception 'USER_NOT_FOUND'; end if;
  v := encode(gen_random_bytes(24),'hex');
  insert into admin_dossier_tokens(token,user_id,admin_id,expires_at) values(v,p_user,auth.uid(),now()+interval '15 minutes');
  perform audit('export_dossier','profiles',p_user::text,'Export du dossier utilisateur');
  return v;
end $$;

-- Appelée uniquement par la fonction Edge (service_role): jeton à usage unique, valable 15 minutes.
create or replace function admin_dossier_fetch(p_token text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare t admin_dossier_tokens; p_user uuid;
begin
  select * into t from admin_dossier_tokens where token=p_token for update;
  if not found or t.used or t.expires_at<now() then raise exception 'TOKEN_INVALID'; end if;
  update admin_dossier_tokens set used=true where token=p_token;
  p_user := t.user_id;
  return jsonb_build_object(
    'generated_at',now(),
    'profile',(select to_jsonb(p) - 'pin_hash' - 'pin' - 'password_hash' from profiles p where p.id=p_user),
    'roles',(select coalesce(jsonb_agg(role),'[]'::jsonb) from user_roles where user_id=p_user),
    'wallets',(select coalesce(jsonb_agg(jsonb_build_object('currency',a.currency,'balance',a.balance,'reserved',a.reserved,'available',a.balance-a.reserved)),'[]'::jsonb)
               from ledger_accounts a where a.owner_id=p_user and a.kind='user'),
    'transactions',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) from (
        select t2.created_at,t2.reference,t2.type,t2.status,t2.currency,t2.amount,t2.fee,e.direction,t2.note
        from ledger_entries e
        join ledger_accounts a on a.id=e.account_id and a.kind='user' and a.owner_id=p_user
        join ledger_transactions t2 on t2.id=e.transaction_id
        order by t2.created_at desc limit 500) x),
    'deposits',(select coalesce(jsonb_agg(to_jsonb(d) order by d.created_at desc),'[]'::jsonb) from (select * from deposit_requests where user_id=p_user order by created_at desc limit 200) d),
    'withdrawals',(select coalesce(jsonb_agg(to_jsonb(w) order by w.created_at desc),'[]'::jsonb) from (select * from withdrawal_requests where user_id=p_user order by created_at desc limit 200) w),
    'cards',(select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at desc),'[]'::jsonb) from (select * from cards where user_id=p_user order by created_at desc) c),
    'card_issuance',(select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb) from (select * from card_issuance_requests where user_id=p_user order by created_at desc limit 100) r),
    'card_transfers',(select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb) from (select * from card_transfers where user_id=p_user order by created_at desc limit 200) r),
    'card_kyc',(select coalesce(jsonb_agg(to_jsonb(k)),'[]'::jsonb) from card_kyc_profiles k where k.user_id=p_user),
    'kyc',(select coalesce(jsonb_agg(to_jsonb(k) order by k.submitted_at desc),'[]'::jsonb) from user_kyc k where k.user_id=p_user),
    'kyc_documents',(select coalesce(jsonb_agg(to_jsonb(d)),'[]'::jsonb) from kyc_documents d where d.user_id=p_user),
    'sponsor',(select jsonb_build_object('referrer_id',r.referrer_id,'name',(select full_name from profiles where id=r.referrer_id)) from referral_relationships r where r.referee_id=p_user limit 1),
    'referees',(select coalesce(jsonb_agg(jsonb_build_object('id',pr.id,'name',pr.full_name,'email',pr.email,'joined',pr.created_at)),'[]'::jsonb)
                from referral_relationships r join profiles pr on pr.id=r.referee_id where r.referrer_id=p_user),
    'commissions_earned',(select coalesce(jsonb_agg(jsonb_build_object('at',c.created_at,'amount',c.amount,'currency',c.currency,'level',c.level,'status',c.status,'from',(select full_name from profiles where id=c.payer_id)) order by c.created_at desc),'[]'::jsonb)
                from (select * from referral_commissions where beneficiary_id=p_user order by created_at desc limit 300) c),
    'mobile_money_accounts',(select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) from mobile_money_accounts m where m.user_id=p_user),
    'security_events',(select coalesce(jsonb_agg(to_jsonb(s) order by s.created_at desc),'[]'::jsonb) from (select * from security_events where user_id=p_user order by created_at desc limit 100) s),
    'support_tickets',(select coalesce(jsonb_agg(to_jsonb(s) order by s.updated_at desc),'[]'::jsonb) from (select * from support_tickets where user_id=p_user order by updated_at desc limit 100) s),
    'notifications',(select coalesce(jsonb_agg(to_jsonb(n) order by n.created_at desc),'[]'::jsonb) from (select * from notifications where user_id=p_user order by created_at desc limit 100) n)
  );
end $$;

revoke all on function admin_log_action(text,uuid,text), admin_close_account(uuid,text), admin_dossier_token(uuid) from public, anon;
grant execute on function admin_log_action(text,uuid,text), admin_close_account(uuid,text), admin_dossier_token(uuid) to authenticated, service_role;
revoke all on function admin_dossier_fetch(text) from public, anon, authenticated;
grant execute on function admin_dossier_fetch(text) to service_role;


-- ===================================================================================
-- ===== PARTIE 020_fx_usd_entry_coupons_seasonal.sql =====
-- ===================================================================================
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


-- ===================================================================================
-- ===== PARTIE 021_kyc_resubmit_keeps_status.sql =====
-- ===================================================================================
-- KATKOB 021 — Un client déjà vérifié qui renvoie des pièces ne perd plus son statut « vérifié » pendant l'examen.
-- (Avant: submit_kyc repassait le profil à « en_cours », ce qui bloquait cartes et opérations jusqu'à la nouvelle approbation.)
-- Le nouveau dossier apparaît quand même dans Admin > Vérifications > En attente. Idempotent.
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
  update profiles set
    kyc_status=case when kyc_status='verifie' then 'verifie' else 'en_cours' end,
    full_name=coalesce(nullif(p_full_name,''),full_name), birth_date=coalesce(p_birth_date,birth_date),
    address=coalesce(nullif(p_address,''),address), country=coalesce(nullif(p_country,''),country), updated_at=now()
  where id=uid;
  return k;
end $$;

-- ---------------------------------------------------------------------------------------------
-- DIAGNOSTIC (à lancer à la main) — retrouver les dossiers KYC et les pièces:
-- select k.id, k.status, k.doc_type, k.submitted_at, p.email, (select count(*) from kyc_documents d where d.kyc_id=k.id) as pieces
--   from user_kyc k join profiles p on p.id=k.user_id order by k.submitted_at desc limit 30;
-- Fichiers envoyés au stockage (même sans dossier créé):
-- select name, created_at from storage.objects where bucket_id='kyc' order by created_at desc limit 30;
-- Récupérer des fichiers envoyés SANS dossier (l'envoi s'est arrêté avant l'enregistrement). Remplacez l'e-mail:
-- with u as (select id from profiles where email='VOTRE_EMAIL'),
--      k as (insert into user_kyc(user_id,doc_type) select id,'carte_identite' from u returning id,user_id)
-- insert into kyc_documents(kyc_id,user_id,kind,storage_path)
-- select k.id,k.user_id,
--   case when o.name ilike '%id_front%' then 'id_front' when o.name ilike '%id_back%' then 'id_back' when o.name ilike '%selfie%' then 'selfie'
--        when o.name ilike '%address%' then 'address_proof' else 'other' end, o.name
-- from k join storage.objects o on o.bucket_id='kyc' and (storage.foldername(o.name))[1]=k.user_id::text;


-- ===================================================================================
-- ===== PARTIE 022_ambiance_music.sql =====
-- ===================================================================================
-- KATKOB 022 — Musique d'ambiance: stockage public des fichiers audio + liste gérée par l'administrateur.
-- À exécuter APRÈS 021. Idempotent.

create table if not exists ambiance_music(
  id uuid primary key default gen_random_uuid(),
  event_id text not null,                                   -- identifiant d'ambiance (noel, halloween, paques...)
  title text not null,
  storage_path text not null unique,                        -- chemin dans le stockage « ambiance-audio »
  active boolean not null default true,
  volume numeric(3,2) not null default 0.5 check (volume>=0 and volume<=1),
  created_at timestamptz not null default now());
create index if not exists ix_ambiance_music_event on ambiance_music(event_id,active);
alter table ambiance_music enable row level security;
drop policy if exists read_active on ambiance_music;
create policy read_active on ambiance_music for select to anon, authenticated using (active);
drop policy if exists admin_select on ambiance_music;
create policy admin_select on ambiance_music for select to authenticated using (is_admin());

-- Stockage: lecture publique, écriture et suppression réservées aux administrateurs
insert into storage.buckets(id,name,public) values('ambiance-audio','ambiance-audio',true)
on conflict (id) do update set public=true;
do $$ begin
  update storage.buckets set file_size_limit=15728640,
    allowed_mime_types=array['audio/mpeg','audio/mp3','audio/mp4','audio/x-m4a','audio/aac','audio/ogg','audio/wav','audio/x-wav','audio/webm']
  where id='ambiance-audio';
exception when others then null; end $$;
drop policy if exists ambiance_audio_read on storage.objects;
create policy ambiance_audio_read on storage.objects for select to anon, authenticated using (bucket_id='ambiance-audio');
drop policy if exists ambiance_audio_admin_insert on storage.objects;
create policy ambiance_audio_admin_insert on storage.objects for insert to authenticated with check (bucket_id='ambiance-audio' and public.is_admin());
drop policy if exists ambiance_audio_admin_delete on storage.objects;
create policy ambiance_audio_admin_delete on storage.objects for delete to authenticated using (bucket_id='ambiance-audio' and public.is_admin());

create or replace function admin_add_music(p_event text,p_title text,p_path text,p_volume numeric default 0.5) returns uuid
language plpgsql security definer set search_path=public as $$
declare v uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_event !~ '^[a-z_]{2,30}$' then raise exception 'INVALID_SETTING'; end if;
  if p_path !~ '^music/[a-z_]{2,30}/[A-Za-z0-9._-]{3,200}$' then raise exception 'INVALID_SETTING'; end if;
  insert into ambiance_music(event_id,title,storage_path,volume)
  values(p_event,left(coalesce(nullif(trim(p_title),''),'Musique'),80),p_path,least(greatest(coalesce(p_volume,0.5),0),1))
  returning id into v;
  perform audit('music_add','ambiance_music',v::text,'Ajout d''une musique: '||p_event);
  return v;
end $$;

create or replace function admin_set_music(p_id uuid,p_active boolean default null,p_volume numeric default null,p_title text default null) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update ambiance_music set
    active = coalesce(p_active, active),
    volume = case when p_volume is null then volume else least(greatest(p_volume,0),1) end,
    title = coalesce(nullif(left(trim(coalesce(p_title,'')),80),''), title)
  where id = p_id;
  perform audit('music_update','ambiance_music',p_id::text,'Modification d''une musique');
end $$;

create or replace function admin_delete_music(p_id uuid) returns text
language plpgsql security definer set search_path=public as $$
declare v text;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  delete from ambiance_music where id=p_id returning storage_path into v;
  perform audit('music_delete','ambiance_music',p_id::text,'Suppression d''une musique');
  return v;   -- le fichier est ensuite supprimé du stockage par l'application (droit administrateur)
end $$;

revoke all on function admin_add_music(text,text,text,numeric), admin_set_music(uuid,boolean,numeric,text), admin_delete_music(uuid) from public, anon;
grant execute on function admin_add_music(text,text,text,numeric), admin_set_music(uuid,boolean,numeric,text), admin_delete_music(uuid) to authenticated, service_role;


-- ===================================================================================
-- ===== PARTIE 023_split_multi_music_modes.sql =====
-- ===================================================================================
-- KATKOB 023 — Partage à plusieurs (parts égales ou personnalisées), recherche de participants (nom, @utilisateur, e-mail, téléphone),
-- réglage « ordre / aléatoire » des musiques d'ambiance. À exécuter APRÈS 022. Idempotent.

-- 0) Réglages autorisés: ajoute 'music_playback'
create or replace function admin_set_setting(p_key text,p_value jsonb,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_key not in ('branding','maintenance','referral_rules','referral_launch_months','points_rules','official_channels','support_hours','convert_rates','seasonal_theme','music_playback') then raise exception 'INVALID_SETTING'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  insert into application_settings(key,value) values(p_key,p_value) on conflict(key) do update set value=excluded.value, updated_at=now();
  perform audit('setting','application_settings',p_key,p_reason,jsonb_build_object('value',p_value));
end $$;

insert into application_settings(key,value,description) values
 ('music_playback','{}'::jsonb,'Lecture des musiques par ambiance: {"noel":"random"} ou {"noel":"order"} (défaut: order)')
on conflict (key) do nothing;

-- 1) Recherche de personnes: nom complet, @utilisateur, e-mail exact, téléphone (chiffres, correspondance de la fin du numéro)
create or replace function search_users(p_q text) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare uid uuid:=auth.uid(); q text:=lower(trim(replace(coalesce(p_q,''),'%',''))); dq text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  q := regexp_replace(q,'^@','');
  if length(q)<2 then return '[]'::jsonb; end if;
  dq := regexp_replace(q,'\D','','g');
  return coalesce((select jsonb_agg(t.x) from (
    select jsonb_build_object('id',p.id,'name',p.full_name,'username',p.username,'avatar',p.avatar_url,
             'via', case when lower(coalesce(p.email,''))=q then 'email'
                         when length(dq)>=8 and right(regexp_replace(coalesce(p.phone,''),'\D','','g'),length(dq))=dq then 'phone'
                         else 'name' end) as x
    from profiles p
    where p.status='active' and p.id<>uid
      and ( lower(coalesce(p.full_name,'')) like '%'||q||'%'
            or lower(coalesce(p.username,'')) like q||'%'
            or lower(coalesce(p.email,''))=q
            or (length(dq)>=8 and right(regexp_replace(coalesce(p.phone,''),'\D','','g'),length(dq))=dq) )
    order by (lower(coalesce(p.email,''))=q) desc, (lower(coalesce(p.username,''))=q) desc, (lower(coalesce(p.full_name,'')) like q||'%') desc, p.full_name
    limit 8) t),'[]'::jsonb);
end $$;

-- 2) Partage à plusieurs: parts égales ou montants personnalisés
--    p_parts = [ {"id":"<uuid>","share":12.50} | {"q":"e-mail, téléphone ou @utilisateur","share":..} , ... ]  (share seulement en mode 'custom')
create or replace function create_split_v2(p_title text,p_total numeric,p_currency text,p_parts jsonb,p_mode text default 'equal',p_days int default 7) returns uuid
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); sid uuid; e jsonb; rid uuid; v text; dv text; ids uuid[]:='{}'; shares numeric[]:='{}'; n int; k int; sh numeric; sum_sh numeric:=0; base numeric;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  perform assert_active(uid);
  if p_total is null or p_total<=0 or p_total<>round(p_total,2) then raise exception 'INVALID_AMOUNT'; end if;
  if p_currency not in ('HTG','USD') then raise exception 'INVALID_CURRENCY'; end if;
  if p_mode not in ('equal','custom') then raise exception 'INVALID_AMOUNT'; end if;
  if coalesce(trim(p_title),'')='' then raise exception 'INVALID_AMOUNT'; end if;
  for e in select value from jsonb_array_elements(coalesce(p_parts,'[]'::jsonb)) loop
    rid := null;
    if (e->>'id') ~ '^[0-9a-fA-F-]{36}$' then
      select id into rid from profiles where id=(e->>'id')::uuid and status='active' and id<>uid;
    else
      v := lower(trim(coalesce(e->>'q','')));
      v := regexp_replace(v,'^@','');
      dv := regexp_replace(v,'\D','','g');
      if v<>'' then
        select id into rid from profiles
         where status='active' and id<>uid
           and ( lower(coalesce(email,''))=v or lower(coalesce(username,''))=v
                 or (length(dv)>=8 and right(regexp_replace(coalesce(phone,''),'\D','','g'),length(dv))=dv) )
         limit 1;
        if rid is null then
          select id into rid from profiles
           where status='active' and id<>uid and lower(coalesce(full_name,''))=v
             and (select count(*) from profiles where status='active' and id<>uid and lower(coalesce(full_name,''))=v)=1
           limit 1;
        end if;
      end if;
    end if;
    if rid is null then raise exception 'RECIPIENT_NOT_FOUND'; end if;
    if rid = any(ids) then continue; end if;
    ids := ids || rid;
    if p_mode='custom' then
      sh := (e->>'share')::numeric;
      if sh is null or sh<=0 or sh<>round(sh,2) then raise exception 'INVALID_AMOUNT'; end if;
      shares := shares || sh;
      sum_sh := sum_sh + sh;
    end if;
  end loop;
  n := coalesce(array_length(ids,1),0);
  if n<1 then raise exception 'PARTICIPANTS_REQUIRED'; end if;
  if p_mode='custom' and sum_sh<>p_total then raise exception 'SPLIT_SUM_MISMATCH'; end if;
  base := round(p_total/n,2);
  if p_mode='equal' and base<=0 then raise exception 'INVALID_AMOUNT'; end if;
  insert into split_payments(organizer_id,title,total,currency,deadline)
  values(uid,left(trim(p_title),80),p_total,p_currency,now()+make_interval(days=>greatest(coalesce(p_days,7),1))) returning id into sid;
  for k in 1..n loop
    sh := case when p_mode='custom' then shares[k] when k=n then p_total-base*(n-1) else base end;
    insert into split_participants(split_id,user_id,share) values(sid,ids[k],sh);
    perform notify(ids[k],'split','Partage de paiement',left(trim(p_title),80)||': votre part est de '||sh::text||' '||p_currency);
  end loop;
  return sid;
end $$;

revoke all on function search_users(text), create_split_v2(text,numeric,text,jsonb,text,int) from public, anon;
grant execute on function search_users(text), create_split_v2(text,numeric,text,jsonb,text,int) to authenticated, service_role;


-- ===================================================================================
-- ===== PARTIE 024_provider_fees_impersonation.sql =====
-- ===================================================================================
-- KATKOB 024 — Frais facturés par ZiiroPay (coût réel des cartes) + prise de contrôle d'un compte par un administrateur.
-- À exécuter APRÈS 023. Idempotent.

-- 0) Réglages autorisés: ajoute 'card_provider_fees'
create or replace function admin_set_setting(p_key text,p_value jsonb,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_key not in ('branding','maintenance','referral_rules','referral_launch_months','points_rules','official_channels','support_hours','convert_rates','seasonal_theme','music_playback','card_provider_fees') then raise exception 'INVALID_SETTING'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  insert into application_settings(key,value) values(p_key,p_value) on conflict(key) do update set value=excluded.value, updated_at=now();
  perform audit('setting','application_settings',p_key,p_reason,jsonb_build_object('value',p_value));
end $$;

-- 1) Tarifs de ZiiroPay (offre « production »): création 2,50 $ + 2 %, recharge 1,50 $ + 2 %
insert into application_settings(key,value,description) values
 ('card_provider_fees','{"creation_fixed":2.5,"creation_percent":2,"funding_fixed":1.5,"funding_percent":2}'::jsonb,
  'Frais facturés par ZiiroPay: création = fixe + % de la recharge initiale; recharge = fixe + % du montant rechargé')
on conflict (key) do nothing;

-- Le coût fournisseur de chaque demande de carte est calculé automatiquement à partir de ces tarifs
create or replace function trg_card_issuance_provider_cost() returns trigger language plpgsql as $$
declare cfg jsonb;
begin
  if coalesce(new.provider_cost,0)=0 then
    select value into cfg from application_settings where key='card_provider_fees';
    if cfg is not null then
      new.provider_cost := round(coalesce((cfg->>'creation_fixed')::numeric,0) + coalesce((cfg->>'creation_percent')::numeric,0)/100*coalesce(new.initial_funding,0), 2);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_card_issuance_provider_cost on card_issuance_requests;
create trigger trg_card_issuance_provider_cost before insert on card_issuance_requests
  for each row execute function trg_card_issuance_provider_cost();

-- 2) Prise de contrôle d'un compte (journalisée)
create table if not exists admin_impersonations(
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null,
  user_id uuid not null,
  reason text not null,
  started_at timestamptz not null default now(),
  ended_at timestamptz);
alter table admin_impersonations enable row level security;
drop policy if exists admin_select on admin_impersonations;
create policy admin_select on admin_impersonations for select to authenticated using (is_admin());

create or replace function admin_impersonation_start(p_user uuid,p_reason text) returns uuid
language plpgsql security definer set search_path=public as $$
declare v uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  if p_user=auth.uid() then raise exception 'FORBIDDEN'; end if;
  insert into admin_impersonations(admin_id,user_id,reason) values(auth.uid(),p_user,trim(p_reason)) returning id into v;
  perform audit('impersonate_start','profiles',p_user::text,trim(p_reason));
  return v;
end $$;

-- Appelée par l'administrateur après son retour à son propre compte (pas besoin du code administrateur)
create or replace function admin_impersonation_end(p_id uuid) returns void
language plpgsql security definer set search_path=public as $$
begin
  update admin_impersonations set ended_at=now() where id=p_id and admin_id=auth.uid() and ended_at is null;
end $$;

revoke all on function admin_impersonation_start(uuid,text), admin_impersonation_end(uuid) from public, anon;
grant execute on function admin_impersonation_start(uuid,text), admin_impersonation_end(uuid) to authenticated, service_role;
