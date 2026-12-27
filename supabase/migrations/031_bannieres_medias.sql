alter table banners add column if not exists media_url text;
insert into storage.buckets(id,name,public) values('banner-media','banner-media',true) on conflict (id) do update set public=true;
drop policy if exists banner_media_admin on storage.objects;
create policy banner_media_admin on storage.objects for insert with check (bucket_id='banner-media' and public.is_admin());
create or replace function banner_media() returns jsonb language sql stable security definer set search_path=public as
$$ select coalesce(jsonb_object_agg(id,media_url),'{}') from banners where media_url is not null and (active or is_admin()) $$;
create or replace function admin_set_banner_media(p_id uuid,p_url text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update banners set media_url=p_url where id=p_id;
  perform audit('banner_media','banners',p_id::text,null);
end $$;
grant execute on function banner_media() to anon, authenticated;
grant execute on function admin_set_banner_media(uuid,text) to authenticated;
