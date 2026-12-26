create or replace function admin_delete_kyc(p_kyc uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb; u uuid;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select user_id into u from user_kyc where id=p_kyc;
  select coalesce(jsonb_agg(d.storage_path),'[]') into v from kyc_documents d where d.kyc_id=p_kyc
    and not exists(select 1 from kyc_documents o where o.storage_path=d.storage_path and o.kyc_id<>p_kyc);
  delete from kyc_documents where kyc_id=p_kyc;
  delete from user_kyc where id=p_kyc;
  update profiles set kyc_status='non_verifie', kyc_level=0 where id=u and kyc_status<>'restreint'
    and not exists(select 1 from user_kyc k where k.user_id=u and k.status='verifie');
  perform audit('delete_kyc','user_kyc',p_kyc::text,p_reason);
  return v;
end $$;

-- Corrige les comptes restés « vérifiés » sans aucun dossier
update profiles p set kyc_status='non_verifie', kyc_level=0
where p.kyc_status='verifie' and not exists(select 1 from user_kyc k where k.user_id=p.id)
  and not exists(select 1 from user_roles r where r.user_id=p.id and r.role='admin');
