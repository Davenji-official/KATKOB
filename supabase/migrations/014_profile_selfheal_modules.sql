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
