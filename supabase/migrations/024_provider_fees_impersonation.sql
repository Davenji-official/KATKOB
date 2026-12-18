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
