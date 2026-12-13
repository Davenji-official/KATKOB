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
