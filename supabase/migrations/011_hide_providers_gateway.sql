-- KATKOB 011 — masquer les prestataires, passerelle unique. À exécuter après 010 (sans danger si rejoué).

-- 1) Moyens de paiement visibles = MonCash / NatCash uniquement (aucun nom de prestataire en base)
do $$ declare r record; begin
  for r in select c.conrelid::regclass as tbl, c.conname from pg_constraint c
           where c.contype='c' and pg_get_constraintdef(c.oid) like '%'||'plop'||'plop'||'%' loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
  end loop;
end $$;
alter table deposit_requests    add constraint deposit_requests_provider_check    check (provider in ('moncash','natcash'));
alter table withdrawal_requests add constraint withdrawal_requests_provider_check check (provider in ('moncash','natcash'));
alter table fx_rates            add constraint fx_rates_channel_check             check (channel in ('moncash','natcash'));

-- 2) États des modules: pas de clé nommant un prestataire
update application_settings set value = value - ('plop'||'plop') where key='modules_state';

-- 3) Table de santé des prestataires: libellés génériques, lisible par les administrateurs seulement
delete from payment_providers;
insert into payment_providers(provider,label) values
  ('gateway','Passerelle de paiement'),('card_issuer','Émetteur de cartes'),('kyc','Vérification d''identité'),('services','Services')
on conflict (provider) do update set label=excluded.label;
drop policy if exists read_all on payment_providers;
drop policy if exists read_all on card_issuers;
update provider_webhooks set provider='gateway' where provider not in ('gateway','card_issuer');
