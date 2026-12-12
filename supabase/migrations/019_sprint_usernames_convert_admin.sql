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
