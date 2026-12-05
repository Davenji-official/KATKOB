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
