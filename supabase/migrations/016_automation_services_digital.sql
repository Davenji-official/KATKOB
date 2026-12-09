-- KATKOB 016 — (1) réconciliation AUTOMATIQUE chaque minute (pg_cron), (2) pipeline de commandes de services automatisé,
-- (3) produits numériques à livraison instantanée (stock KATKOB / vendeurs). À exécuter après 015.

-- ===== 1) Planificateur interne: appelle l'Edge Function process-pending chaque minute =====
do $$ begin create extension if not exists pg_cron with schema pg_catalog; exception when others then raise notice 'pg_cron: activez-le dans Database > Extensions puis relancez ce script'; end $$;
do $$ begin create extension if not exists pg_net with schema extensions; exception when others then raise notice 'pg_net: activez-le dans Database > Extensions puis relancez ce script'; end $$;

create or replace function run_process_pending() returns void language plpgsql security definer set search_path=public, extensions as $$
declare u text; k text;
begin
  select value into u from admin_secrets where key='functions_url';
  select value into k from admin_secrets where key='cron_secret';
  if u is null or k is null then return; end if;
  perform net.http_post(url := rtrim(u,'/')||'/process-pending', headers := jsonb_build_object('Content-Type','application/json','x-cron-secret',k), body := '{}'::jsonb, timeout_milliseconds := 25000);
end $$;
-- amorçage (SQL Editor, une fois): select admin_bootstrap_cron('https://REF.supabase.co/functions/v1','VOTRE_CRON_SECRET');
create or replace function admin_bootstrap_cron(p_functions_url text,p_secret text) returns void language plpgsql security definer set search_path=public, extensions as $$
begin
  insert into admin_secrets(key,value) values('functions_url',p_functions_url),('cron_secret',p_secret) on conflict(key) do update set value=excluded.value;
end $$;
do $$ begin
  perform cron.schedule('katkob-process-pending','* * * * *','select public.run_process_pending()');
exception when others then raise notice 'Planification non créée (pg_cron absent): %', sqlerrm; end $$;

-- ===== 2) Pipeline de commandes de services =====
alter table service_orders add column if not exists submitted boolean not null default false;
alter table service_orders add column if not exists provider_status text;
alter table service_orders add column if not exists attempts int not null default 0;
alter table service_orders add column if not exists updated_at timestamptz not null default now();

create or replace function service_order_mark_submitted(p_ref text) returns boolean language plpgsql security definer set search_path=public as $$
declare n int;
begin   -- verrou atomique: une seule soumission possible par commande (anti-doublon)
  update service_orders set submitted=true, status='en_traitement', attempts=attempts+1, updated_at=now() where reference=p_ref and not submitted and status in ('en_attente','en_traitement');
  get diagnostics n=row_count; return n>0;
end $$;
create or replace function service_order_reset(p_ref text) returns void language sql security definer set search_path=public as
$$ update service_orders set submitted=false, status='en_attente', updated_at=now() where reference=p_ref and status='en_traitement' $$;
create or replace function service_order_set_provider(p_ref text,p_provider_ref text,p_status text) returns void language sql security definer set search_path=public as
$$ update service_orders set provider_reference=coalesce(p_provider_ref,provider_reference), provider_status=coalesce(p_status,provider_status), updated_at=now() where reference=p_ref $$;

-- États des modules: recharges et factures exigent un fournisseur réel branché; produits numériques fonctionnent avec le stock KATKOB
update application_settings set value = value || '{"airtime":"configuration_requise","bills":"configuration_requise","digital":"operationnel"}'::jsonb, updated_at=now() where key='modules_state';

-- ===== 3) Produits numériques: stock, livraison instantanée, historique =====
alter table digital_products add column if not exists delivery_kind text not null default 'code' check (delivery_kind in ('code','file'));
alter table digital_products add column if not exists owner text not null default 'katkob' check (owner in ('katkob','vendor','supplier'));
alter table digital_products add column if not exists vendor_id uuid references profiles(id);
alter table digital_products add column if not exists commission_pct numeric(6,3) not null default 0;

create table if not exists digital_stock(
  id uuid primary key default gen_random_uuid(), product_id uuid not null references digital_products(id) on delete cascade,
  secret text, file_path text, status text not null default 'disponible' check (status in ('disponible','livre','retire')),
  delivered_to uuid references profiles(id), delivered_at timestamptz, created_at timestamptz not null default now(),
  check (secret is not null or file_path is not null)
);
create index if not exists ix_stock_avail on digital_stock(product_id,status,created_at);
create table if not exists digital_purchases(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), product_id uuid not null references digital_products(id),
  stock_id uuid unique references digital_stock(id), price numeric(20,2) not null, currency text not null, ledger_tx_id uuid,
  idempotency_key text unique, created_at timestamptz not null default now()
);
do $$ declare t text; begin
  foreach t in array array['digital_stock','digital_purchases'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('drop policy if exists admin_select on public.%I', t);
    execute format('create policy admin_select on public.%I for select to authenticated using (is_admin())', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
drop policy if exists own_select on digital_purchases; create policy own_select on digital_purchases for select to authenticated using (user_id=auth.uid());

insert into storage.buckets(id,name,public) values('digital','digital',false) on conflict (id) do nothing;
drop policy if exists digital_admin_write on storage.objects; create policy digital_admin_write on storage.objects for insert to authenticated with check (bucket_id='digital' and is_admin());
drop policy if exists digital_buyer_read on storage.objects;
create policy digital_buyer_read on storage.objects for select to authenticated using (bucket_id='digital' and (is_admin() or exists(
  select 1 from digital_stock s join digital_purchases p on p.stock_id=s.id where s.file_path=storage.objects.name and p.user_id=auth.uid())));

create or replace function digital_catalog() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'vendor',d.vendor,'description',d.description,'price',d.price,'currency',d.currency,'kind',d.delivery_kind,
    'stock',(select count(*) from digital_stock s where s.product_id=d.id and s.status='disponible')) order by d.name),'[]'::jsonb)
  from digital_products d where d.available $$;

-- Achat: débit, répartition et livraison dans UNE transaction; une unité de stock ne peut être livrée qu'une fois
create or replace function purchase_digital_product(p_product uuid,p_idem text) returns jsonb language plpgsql security definer set search_path=public, extensions as $$
declare uid uuid:=auth.uid(); pr digital_products; st digital_stock; acc uuid; vacc uuid; v_key text; v_fee numeric; v_tx uuid; pur digital_purchases; ent jsonb;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(p_idem,'')='' then raise exception 'IDEMPOTENCY_REQUIRED'; end if;
  perform assert_active(uid);
  v_key := uid::text||':'||p_idem;
  select * into pur from digital_purchases where idempotency_key=v_key;
  if found then return jsonb_build_object('purchase_id',pur.id,'replayed',true); end if;
  select * into pr from digital_products where id=p_product and available;
  if not found then raise exception 'PRODUCT_UNAVAILABLE'; end if;
  select * into st from digital_stock where product_id=p_product and status='disponible' order by created_at for update skip locked limit 1;
  if not found then raise exception 'OUT_OF_STOCK'; end if;
  acc := user_acc(uid,pr.currency);
  perform 1 from ledger_accounts where id=acc for update;
  if (select balance-reserved from ledger_accounts where id=acc)<pr.price then raise exception 'INSUFFICIENT_FUNDS'; end if;
  v_fee := case when pr.owner='vendor' and pr.vendor_id is not null then round(pr.price*pr.commission_pct/100,2) else pr.price end;
  ent := jsonb_build_array(jsonb_build_object('account',acc,'direction','debit','amount',pr.price));
  if v_fee>0 then ent := ent || jsonb_build_array(jsonb_build_object('account',sys_account('fees',pr.currency),'direction','credit','amount',v_fee)); end if;
  if pr.price-v_fee>0 then
    vacc := user_acc(pr.vendor_id,pr.currency);
    ent := ent || jsonb_build_array(jsonb_build_object('account',vacc,'direction','credit','amount',pr.price-v_fee));
  end if;
  v_tx := ledger_post('digital',pr.currency,pr.price,v_fee,uid,pr.vendor_id,'Produit numérique: '||pr.name,'dig:'||v_key,jsonb_build_object('product',pr.id),ent);
  update digital_stock set status='livre', delivered_to=uid, delivered_at=now() where id=st.id;
  insert into digital_purchases(user_id,product_id,stock_id,price,currency,ledger_tx_id,idempotency_key) values(uid,pr.id,st.id,pr.price,pr.currency,v_tx,v_key) returning * into pur;
  perform after_financial_tx(v_tx);
  perform notify(uid,'digital','Achat livré',pr.name);
  return jsonb_build_object('purchase_id',pur.id,'name',pr.name,'kind',pr.delivery_kind,'secret',st.secret,'file_path',st.file_path);
end $$;

create or replace function my_digital_purchases() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',d.name,'vendor',d.vendor,'kind',d.delivery_kind,'secret',s.secret,'file_path',s.file_path,'price',p.price,'currency',p.currency,'at',p.created_at) order by p.created_at desc),'[]'::jsonb)
  from digital_purchases p join digital_products d on d.id=p.product_id join digital_stock s on s.id=p.stock_id where p.user_id=auth.uid() $$;

create or replace function admin_add_stock(p_product uuid,p_secrets text[],p_files text[] default null) returns int language plpgsql security definer set search_path=public as $$
declare n int:=0; x text;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_secrets is not null then foreach x in array p_secrets loop if coalesce(trim(x),'')<>'' then insert into digital_stock(product_id,secret) values(p_product,trim(x)); n:=n+1; end if; end loop; end if;
  if p_files is not null then foreach x in array p_files loop if coalesce(trim(x),'')<>'' then insert into digital_stock(product_id,file_path) values(p_product,trim(x)); n:=n+1; end if; end loop; end if;
  perform audit('add_stock','digital_products',p_product::text,null,jsonb_build_object('count',n));
  return n;
end $$;
create or replace function admin_set_product_delivery(p_id uuid,p_kind text,p_owner text,p_vendor uuid,p_commission numeric) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  update digital_products set delivery_kind=p_kind, owner=p_owner, vendor_id=p_vendor, commission_pct=coalesce(p_commission,0) where id=p_id;
  perform audit('product_delivery','digital_products',p_id::text,null);
end $$;
create or replace function admin_stock_overview() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'vendor',d.vendor,'description',d.description,'price',d.price,'currency',d.currency,'available',d.available,'kind',d.delivery_kind,'owner',d.owner,'commission',d.commission_pct,
     'stock',(select count(*) from digital_stock s where s.product_id=d.id and s.status='disponible'),'sold',(select count(*) from digital_stock s where s.product_id=d.id and s.status='livre')) order by d.name),'[]'::jsonb) from digital_products d);
end $$;

-- ===== 4) Partages (split) expirés: remboursement AUTOMATIQUE, sans intervention =====
create or replace function expire_open_splits() returns int language plpgsql security definer set search_path=public as $$
declare s record; p record; n int:=0;
begin
  for s in select * from split_payments where status='ouvert' and deadline<now() for update skip locked loop
    for p in select * from split_participants where split_id=s.id and paid and not refunded loop
      perform ledger_post('split_refund',s.currency,p.share,0,s.organizer_id,p.user_id,'Remboursement split: '||s.title,'splitref:'||p.id,'{}'::jsonb,
        jsonb_build_array(jsonb_build_object('account',sys_account('pending',s.currency),'direction','debit','amount',p.share),
                          jsonb_build_object('account',user_acc(p.user_id,s.currency),'direction','credit','amount',p.share)));
      update split_participants set refunded=true where id=p.id;
    end loop;
    update split_payments set status='annule' where id=s.id;
    perform notify(s.organizer_id,'split','Partage expiré',s.title||': délai dépassé, les parts payées ont été remboursées.');
    n:=n+1;
  end loop;
  return n;
end $$;

-- ===== Privilèges =====
do $$ declare f record;
  usr text[] := array['digital_catalog','purchase_digital_product','my_digital_purchases','admin_add_stock','admin_set_product_delivery','admin_stock_overview'];
  svc text[] := array['expire_open_splits','run_process_pending','admin_bootstrap_cron','service_order_mark_submitted','service_order_reset','service_order_set_provider'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(usr||svc) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any(usr) then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
select 'OK 016' as resultat;
