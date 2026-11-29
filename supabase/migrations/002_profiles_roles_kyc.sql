-- KATKOB 002 — profils, rôles, KYC, sécurité
create table if not exists profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text, username text, email text, phone text,
  country text default 'HT', address text, birth_date date, avatar_url text,
  primary_currency text not null default 'HTG' check (primary_currency in ('HTG','USD')),
  locale text not null default 'fr' check (locale in ('fr','ht','en')),
  status text not null default 'active' check (status in ('active','restricted','suspended','closed')),
  kyc_status text not null default 'non_verifie' check (kyc_status in ('non_verifie','en_cours','verifie','refuse','restreint')),
  kyc_level int not null default 0 check (kyc_level between 0 and 3),
  referral_code text not null unique,
  referred_by uuid references profiles(id),
  is_ambassador boolean not null default false,
  is_elite boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists ux_profiles_phone on profiles(phone) where phone is not null and phone<>'';
create unique index if not exists ux_profiles_username on profiles(lower(username)) where username is not null;

create table if not exists user_roles(
  user_id uuid not null references profiles(id) on delete cascade,
  role text not null check (role in ('user','merchant','business','ambassador','support','admin')),
  primary key(user_id, role)
);

create or replace function is_admin() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role='admin') $$;
create or replace function is_staff() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from user_roles where user_id=auth.uid() and role in ('admin','support')) $$;

create or replace function gen_referral_code() returns text language plpgsql as $$
declare c text;
begin
  loop
    c := 'KTK'||upper(substr(encode(gen_random_bytes(4),'hex'),1,6));
    exit when not exists(select 1 from profiles where referral_code=c);
  end loop;
  return c;
end $$;

create table if not exists user_kyc(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  doc_type text not null check (doc_type in ('carte_identite','passeport','permis','autre')),
  full_name text, birth_date date, address text, country text,
  status text not null default 'en_cours' check (status in ('en_cours','verifie','refuse','restreint','complement_requis')),
  provider_ref text, submitted_at timestamptz not null default now(), decided_at timestamptz
);
create table if not exists kyc_documents(
  id uuid primary key default gen_random_uuid(),
  kyc_id uuid not null references user_kyc(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  kind text not null check (kind in ('id_front','id_back','selfie','address_proof','other')),
  storage_path text not null, created_at timestamptz not null default now()
);
create table if not exists kyc_reviews(
  id uuid primary key default gen_random_uuid(),
  kyc_id uuid not null references user_kyc(id) on delete cascade,
  reviewer_id uuid references profiles(id), decision text not null, note text,
  created_at timestamptz not null default now()
);
create table if not exists user_devices(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  device_label text, platform text, last_seen timestamptz not null default now(),
  unique(user_id, device_label)
);
create table if not exists security_events(
  id bigserial primary key,
  user_id uuid references profiles(id) on delete cascade,
  event text not null, detail jsonb default '{}', created_at timestamptz not null default now()
);
create table if not exists admin_audit_logs(
  id bigserial primary key,
  admin_id uuid, action text not null, target_type text, target_id text,
  reason text, detail jsonb default '{}', created_at timestamptz not null default now()
);

create or replace function audit(p_action text,p_type text,p_target text,p_reason text,p_detail jsonb default '{}') returns void
language sql security definer set search_path=public as
$$ insert into admin_audit_logs(admin_id,action,target_type,target_id,reason,detail) values(auth.uid(),p_action,p_type,p_target,p_reason,p_detail) $$;

create or replace function assert_active(p_uid uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from profiles where id=p_uid and status='active') then raise exception 'ACCOUNT_RESTRICTED'; end if;
end $$;

create or replace function attach_referral(p_code text) returns void language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); r uuid; cur uuid; i int:=0;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if exists(select 1 from profiles where id=uid and referred_by is not null) then raise exception 'REFERRAL_ALREADY_SET'; end if;
  select id into r from profiles where referral_code=upper(trim(p_code));
  if r is null then raise exception 'REFERRAL_CODE_INVALID'; end if;
  if r=uid then raise exception 'SELF_REFERRAL'; end if;
  cur:=r;
  while cur is not null and i<20 loop
    if cur=uid then raise exception 'REFERRAL_CYCLE'; end if;
    select referred_by into cur from profiles where id=cur; i:=i+1;
  end loop;
  update profiles set referred_by=r where id=uid;
  insert into referral_relationships(referrer_id,referee_id) values(r,uid) on conflict do nothing;
end $$;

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
  update profiles set kyc_status='en_cours', full_name=coalesce(nullif(p_full_name,''),full_name), birth_date=coalesce(p_birth_date,birth_date), address=coalesce(nullif(p_address,''),address), country=coalesce(nullif(p_country,''),country), updated_at=now() where id=uid;
  return k;
end $$;

create or replace function admin_review_kyc(p_kyc uuid,p_decision text,p_note text,p_level int) returns void
language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_decision not in ('verifie','refuse','restreint','complement_requis') then raise exception 'INVALID_DECISION'; end if;
  select user_id into u from user_kyc where id=p_kyc;
  update user_kyc set status=p_decision, decided_at=now() where id=p_kyc;
  insert into kyc_reviews(kyc_id,reviewer_id,decision,note) values(p_kyc,auth.uid(),p_decision,p_note);
  update profiles set kyc_status=case p_decision when 'complement_requis' then 'en_cours' else p_decision end,
         kyc_level=case when p_decision='verifie' then greatest(1,coalesce(p_level,1)) else kyc_level end where id=u;
  perform notify(u,'kyc','Vérification d''identité','Décision: '||p_decision||coalesce(' — '||p_note,''));
  perform audit('kyc_review','user_kyc',p_kyc::text,p_note,jsonb_build_object('decision',p_decision,'level',p_level));
end $$;

create or replace function register_device(p_label text,p_platform text) returns void language sql security definer set search_path=public as
$$ insert into user_devices(user_id,device_label,platform) values(auth.uid(),p_label,p_platform)
   on conflict(user_id,device_label) do update set last_seen=now() $$;
create or replace function log_security_event(p_event text,p_detail jsonb default '{}') returns void language sql security definer set search_path=public as
$$ insert into security_events(user_id,event,detail) values(auth.uid(),p_event,p_detail) $$;

create or replace function resolve_recipient(p_identifier text) returns jsonb language plpgsql security definer set search_path=public as $$
declare r record; v text:=lower(trim(p_identifier));
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into r from profiles where status='active' and id<>auth.uid() and (lower(email)=v or phone=trim(p_identifier) or lower(username)=v or id::text=v) limit 1;
  if not found then return jsonb_build_object('found',false); end if;
  return jsonb_build_object('found',true,'name',coalesce(nullif(r.full_name,''),'Utilisateur KATKOB'),'verified',r.kyc_status='verifie');
end $$;
