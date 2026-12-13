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
