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
