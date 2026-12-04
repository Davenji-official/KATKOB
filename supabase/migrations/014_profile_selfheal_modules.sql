-- KATKOB 014 — réparation des comptes sans profil (« Cannot coerce the result to a single JSON object »)
-- + activation des modules MonCash, NatCash et Cartes. À exécuter après 013.

create or replace function create_profile_for(p_id uuid,p_email text,p_meta jsonb) returns void language plpgsql security definer set search_path=public as $$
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

-- le compte connecté se répare lui-même s'il n'a pas de profil
create or replace function ensure_profile() returns uuid language plpgsql security definer set search_path=public as $$
declare u record;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if not exists(select 1 from profiles where id=auth.uid()) then
    select id,email,raw_user_meta_data into u from auth.users where id=auth.uid();
    perform create_profile_for(u.id,u.email,coalesce(u.raw_user_meta_data,'{}'::jsonb));
  end if;
  return auth.uid();
end $$;

-- réparation immédiate de tous les comptes existants sans profil
do $$ declare r record; begin
  for r in select id,email,raw_user_meta_data from auth.users u where not exists(select 1 from profiles p where p.id=u.id) loop
    perform create_profile_for(r.id,r.email,coalesce(r.raw_user_meta_data,'{}'::jsonb));
  end loop;
end $$;

-- activation des modules (MonCash, NatCash, Cartes)
update application_settings set value = value || '{"moncash":"operationnel","natcash":"operationnel","cards":"operationnel"}'::jsonb, updated_at=now() where key='modules_state';

revoke all on function create_profile_for(uuid,text,jsonb) from public, anon, authenticated;
grant execute on function create_profile_for(uuid,text,jsonb) to service_role;
revoke all on function ensure_profile() from public, anon, authenticated;
grant execute on function ensure_profile() to authenticated, service_role;

select (select count(*) from auth.users) as comptes, (select count(*) from profiles) as profils, (select value from application_settings where key='modules_state') as modules;
