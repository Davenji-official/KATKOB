-- KATKOB 009 — configuration initiale (tarifs, plafonds, missions). TOUT est modifiable par l'admin et à valider avec vos partenaires.
insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,max_fee,reason)
select v.a, v.b::text, v.c::numeric, v.d::numeric, v.e::numeric, v.f::numeric, v.g from (values
 ('transfer',null,0.5,0,0,null,'Frais de référence lancement (à valider)'),
 ('deposit',null,0,0,0,null,'Dépôt gratuit au lancement (à valider)'),
 ('withdrawal',null,1.5,0,0,null,'À valider'),
 ('merchant_payment',null,1.5,0,0,null,'À valider'),
 ('bulk_payment',null,0.5,0,0,null,'À valider'),
 ('service_airtime',null,0,0,0,null,'À valider'),
 ('service_bill',null,0,0,0,null,'À valider'),
 ('service_digital',null,0,0,0,null,'À valider'),
 ('service_card_load',null,1.0,0,0,null,'À valider')
) v(a,b,c,d,e,f,g)
where not exists(select 1 from fee_schedules);

insert into tx_limits(kyc_level,tx_type,currency,per_tx,per_day)
select l,t,c,
  case c when 'HTG' then (array[25000,100000,500000,2000000])[l+1] else (array[200,800,4000,15000])[l+1] end,
  case c when 'HTG' then (array[50000,250000,1000000,5000000])[l+1] else (array[400,2000,8000,40000])[l+1] end
from generate_series(0,3) l, unnest(array['transfer','deposit','withdrawal']) t, unnest(array['HTG','USD']) c
on conflict do nothing;

insert into gamification_missions(code,title,description,kind,trigger_type,target_count,reward_points) values
 ('daily_first_tx','Première opération du jour','Effectuez une opération financière confirmée','daily','any',1,10),
 ('daily_transfer','Envoyer de l''argent','Faites un transfert KATKOB','daily','transfer',1,15),
 ('monthly_5_tx','5 opérations ce mois-ci','Réalisez 5 opérations confirmées','monthly','any',5,60),
 ('monthly_merchant','Payer un marchand','Réglez un marchand KATKOB','monthly','merchant_payment',1,40)
on conflict (code) do nothing;

insert into reward_catalog(name,description,cost_points,kind,value_amount,currency) select * from (values
 ('Bonus 100 HTG','Crédité dans votre portefeuille HTG',500,'cash',100,'HTG'),
 ('Bonus 1 USD','Crédité dans votre portefeuille USD',500,'cash',1,'USD')) v(a,b,c,d,e,f)
where not exists(select 1 from reward_catalog);

-- Comptes système initiaux
select sys_account(k,c) from unnest(array['fees','commissions','provider_settlement','pending','cashback_pool','refunds','reserve']) k, unnest(array['HTG','USD']) c;

-- Contrôle final d'intégrité (doit retourner [])
select ledger_integrity_check();
