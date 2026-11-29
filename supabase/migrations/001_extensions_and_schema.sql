-- KATKOB 001 — extensions, paramètres applicatifs
create extension if not exists pgcrypto;

create table if not exists application_settings(
  key text primary key,
  value jsonb not null,
  description text,
  updated_at timestamptz not null default now()
);

insert into application_settings(key,value,description) values
 ('launch_date', to_jsonb(to_char(now(),'YYYY-MM-DD')), 'Date de lancement: début de la phase de lancement du parrainage'),
 ('referral_launch_months','6'::jsonb,'Durée de la phase de lancement (mois)'),
 ('referral_rules','{"launch":{"l1":0.15},"normal":{"l1":0.20,"l1_elite":0.25,"l2":0.05,"l3":0.02},"ambassador_threshold":20,"elite_threshold":100}'::jsonb,'Règles de parrainage (à valider juridiquement avant activation)'),
 ('points_rules','{"HTG":0.01,"USD":1}'::jsonb,'Points de fidélité par unité de devise'),
 ('modules_state','{"auth":"operationnel","wallet":"operationnel","transfers":"operationnel","payments":"operationnel","moncash":"configuration_requise","natcash":"configuration_requise","plopplop":"configuration_requise","cards":"configuration_requise","kyc_provider":"configuration_requise","airtime":"configuration_requise","bills":"configuration_requise","digital":"configuration_requise","sms":"configuration_requise","push":"configuration_requise"}'::jsonb,'État de chaque module: operationnel | configuration_requise | indisponible'),
 ('official_channels','{"whatsapp":"","telegram":"","instagram":"","facebook":"","x":"","youtube":"","website":"https://katkob.cash"}'::jsonb,'Canaux officiels (liens)'),
 ('support_hours','"Support par tickets. Aucune couverture 24/7 annoncée."'::jsonb,'Texte de support')
on conflict (key) do nothing;
