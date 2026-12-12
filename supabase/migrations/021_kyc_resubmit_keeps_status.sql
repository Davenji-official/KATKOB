-- KATKOB 021 — Un client déjà vérifié qui renvoie des pièces ne perd plus son statut « vérifié » pendant l'examen.
-- (Avant: submit_kyc repassait le profil à « en_cours », ce qui bloquait cartes et opérations jusqu'à la nouvelle approbation.)
-- Le nouveau dossier apparaît quand même dans Admin > Vérifications > En attente. Idempotent.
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
  update profiles set
    kyc_status=case when kyc_status='verifie' then 'verifie' else 'en_cours' end,
    full_name=coalesce(nullif(p_full_name,''),full_name), birth_date=coalesce(p_birth_date,birth_date),
    address=coalesce(nullif(p_address,''),address), country=coalesce(nullif(p_country,''),country), updated_at=now()
  where id=uid;
  return k;
end $$;

-- ---------------------------------------------------------------------------------------------
-- DIAGNOSTIC (à lancer à la main) — retrouver les dossiers KYC et les pièces:
-- select k.id, k.status, k.doc_type, k.submitted_at, p.email, (select count(*) from kyc_documents d where d.kyc_id=k.id) as pieces
--   from user_kyc k join profiles p on p.id=k.user_id order by k.submitted_at desc limit 30;
-- Fichiers envoyés au stockage (même sans dossier créé):
-- select name, created_at from storage.objects where bucket_id='kyc' order by created_at desc limit 30;
-- Récupérer des fichiers envoyés SANS dossier (l'envoi s'est arrêté avant l'enregistrement). Remplacez l'e-mail:
-- with u as (select id from profiles where email='VOTRE_EMAIL'),
--      k as (insert into user_kyc(user_id,doc_type) select id,'carte_identite' from u returning id,user_id)
-- insert into kyc_documents(kyc_id,user_id,kind,storage_path)
-- select k.id,k.user_id,
--   case when o.name ilike '%id_front%' then 'id_front' when o.name ilike '%id_back%' then 'id_back' when o.name ilike '%selfie%' then 'selfie'
--        when o.name ilike '%address%' then 'address_proof' else 'other' end, o.name
-- from k join storage.objects o on o.bucket_id='kyc' and (storage.foldername(o.name))[1]=k.user_id::text;
