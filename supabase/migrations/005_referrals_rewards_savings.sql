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
