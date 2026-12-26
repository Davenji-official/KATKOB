create or replace function admin_replace_kyc_doc(p_kyc uuid,p_kind text,p_path text) returns void language plpgsql security definer set search_path=public as $$
declare u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select user_id into u from user_kyc where id=p_kyc;
  if u is null or p_path not like u::text||'/%' then raise exception 'INVALID'; end if;
  delete from kyc_documents where kyc_id=p_kyc and kind=p_kind;
  insert into kyc_documents(kyc_id,user_id,kind,storage_path) values(p_kyc,u,p_kind,p_path);
  perform audit('replace_kyc_doc','user_kyc',p_kyc::text,p_kind);
end $$;
grant execute on function admin_replace_kyc_doc(uuid,text,text) to authenticated;
drop policy if exists kyc_admin_insert on storage.objects;
create policy kyc_admin_insert on storage.objects for insert with check (bucket_id='kyc' and public.is_admin());
