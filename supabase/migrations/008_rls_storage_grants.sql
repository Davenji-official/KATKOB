-- KATKOB 008 — RLS, stockage privé, temps réel, privilèges
-- 1) Activer RLS partout + lecture admin
do $$ declare r record; begin
  for r in select tablename from pg_tables where schemaname='public' loop
    execute format('alter table public.%I enable row level security', r.tablename);
    execute format('drop policy if exists admin_select on public.%I', r.tablename);
    execute format('create policy admin_select on public.%I for select to authenticated using (is_admin())', r.tablename);
  end loop;
end $$;

-- 2) Politiques utilisateur (lecture seule; toute écriture financière passe par fonctions serveur)
create or replace function _pol(p_table text,p_name text,p_using text) returns void language plpgsql as $$
begin
  execute format('drop policy if exists %I on public.%I', p_name, p_table);
  execute format('create policy %I on public.%I for select to authenticated using (%s)', p_name, p_table, p_using);
end $$;

select _pol('profiles','own_select','id=auth.uid()');
select _pol('user_roles','own_select','user_id=auth.uid()');
select _pol('wallets','own_select','user_id=auth.uid()');
select _pol('ledger_accounts','own_select','owner_id=auth.uid() or (business_id is not null and is_business_member(business_id))');
select _pol('ledger_entries','own_select','account_id in (select id from ledger_accounts)');
select _pol('ledger_transactions','own_select','exists(select 1 from ledger_entries e where e.transaction_id=ledger_transactions.id)');
select _pol('deposit_requests','own_select','user_id=auth.uid()');
select _pol('withdrawal_requests','own_select','user_id=auth.uid()');
select _pol('mobile_money_accounts','own_select','user_id=auth.uid()');
select _pol('payment_requests','own_select','merchant_id=auth.uid() or paid_by=auth.uid() or (business_id is not null and is_business_member(business_id))');
select _pol('split_payments','own_select','organizer_id=auth.uid() or exists(select 1 from split_participants p where p.split_id=split_payments.id and p.user_id=auth.uid())');
select _pol('split_participants','own_select','user_id=auth.uid() or exists(select 1 from split_payments s where s.id=split_participants.split_id and s.organizer_id=auth.uid())');
select _pol('service_orders','own_select','user_id=auth.uid()');
select _pol('cards','own_select','user_id=auth.uid() or (business_id is not null and has_business_perm(business_id,''cards''))');
select _pol('card_limits','own_select','card_id in (select id from cards)');
select _pol('card_transactions','own_select','user_id=auth.uid()');
select _pol('card_authorizations','own_select','card_id in (select id from cards)');
select _pol('card_events','own_select','card_id in (select id from cards)');
select _pol('card_disputes','own_select','user_id=auth.uid()');
select _pol('user_subscriptions','own_select','user_id=auth.uid()');
select _pol('subscription_alerts','own_select','user_id=auth.uid()');
select _pol('merchant_authorizations','own_select','user_id=auth.uid()');
select _pol('recurring_payment_events','own_select','user_id=auth.uid()');
select _pol('referral_relationships','own_select','referrer_id=auth.uid() or referee_id=auth.uid()');
select _pol('referral_commissions','own_select','beneficiary_id=auth.uid()');
select _pol('referral_codes','own_select','user_id=auth.uid()');
select _pol('referral_monthly_statistics','own_select','user_id=auth.uid()');
select _pol('ambassador_applications','own_select','user_id=auth.uid()');
select _pol('ambassador_status_history','own_select','user_id=auth.uid()');
select _pol('cashback_transactions','own_select','user_id=auth.uid()');
select _pol('loyalty_accounts','own_select','user_id=auth.uid()');
select _pol('loyalty_entries','own_select','user_id=auth.uid()');
select _pol('user_rewards','own_select','user_id=auth.uid()');
select _pol('user_missions','own_select','user_id=auth.uid()');
select _pol('savings_goals','own_select','user_id=auth.uid()');
select _pol('savings_entries','own_select','user_id=auth.uid()');
select _pol('budgets','own_select','user_id=auth.uid()');
select _pol('notifications','own_select','user_id=auth.uid()');
select _pol('support_tickets','own_select','user_id=auth.uid() or is_staff()');
select _pol('support_messages','own_select','exists(select 1 from support_tickets t where t.id=support_messages.ticket_id and (t.user_id=auth.uid() or is_staff()))');
select _pol('user_kyc','own_select','user_id=auth.uid()');
select _pol('kyc_documents','own_select','user_id=auth.uid()');
select _pol('kyc_reviews','own_select','kyc_id in (select id from user_kyc)');
select _pol('user_devices','own_select','user_id=auth.uid()');
select _pol('security_events','own_select','user_id=auth.uid()');
-- entreprises
select _pol('businesses','member_select','is_business_member(id)');
select _pol('business_members','member_select','is_business_member(business_id)');
select _pol('business_cards','member_select','is_business_member(business_id)');
select _pol('business_invoices','member_select','is_business_member(business_id)');
select _pol('bulk_payment_batches','member_select','is_business_member(business_id)');
select _pol('bulk_payment_items','member_select','exists(select 1 from bulk_payment_batches b where b.id=bulk_payment_items.batch_id and is_business_member(b.business_id))');
select _pol('api_keys_metadata','member_select','has_business_perm(business_id,''manage_keys'')');
select _pol('api_logs','member_select','has_business_perm(business_id,''manage_keys'')');
-- catalogues et configuration lisibles par tout utilisateur connecté
select _pol('application_settings','read_all','true');
select _pol('fee_schedules','read_all','active');
select _pol('tx_limits','read_all','true');
select _pol('cashback_campaigns','read_all','active');
select _pol('reward_catalog','read_all','active');
select _pol('gamification_missions','read_all','active');
select _pol('digital_products','read_all','available');
select _pol('card_issuers','read_all','true');
select _pol('business_roles','read_all','true');
select _pol('business_permissions','read_all','true');
select _pol('announcements','read_all','active');
select _pol('payment_providers','read_all','true');
drop function _pol(text,text,text);

-- Mise à jour du profil: colonnes limitées
drop policy if exists own_update on profiles;
create policy own_update on profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

-- 3) Privilèges de table
revoke all on all tables in schema public from anon;
revoke insert, update, delete, truncate on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;
grant update(full_name,username,phone,address,birth_date,avatar_url,primary_currency,locale,country) on profiles to authenticated;
revoke select on all sequences in schema public from anon;

-- 4) Privilèges de fonctions: tout est interdit, puis liste blanche des RPC client
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;

do $$ declare f record; names text[] := array[
 'is_admin','is_staff','is_business_member','has_business_perm','quote_fee','resolve_recipient','attach_referral','submit_kyc','register_device','log_security_event',
 'transfer_funds','request_deposit','request_withdrawal','create_payment_request','lookup_payment_request','pay_payment_request','cancel_payment_request',
 'create_split','pay_split_share','cancel_split','create_service_order','set_budget','spending_stats',
 'referral_dashboard','claim_referral_earnings','apply_ambassador','claim_mission','redeem_reward','leaderboard',
 'create_savings_goal','deposit_to_goal','withdraw_from_goal','open_card_dispute','detect_recurring','update_subscription_alerts','request_merchant_cancellation',
 'create_business','invite_business_member','business_fund','business_withdraw','create_business_payment_request','create_bulk_batch','approve_bulk_batch','process_bulk_batch',
 'create_business_api_key','revoke_business_api_key','mark_notifications_read','create_ticket','add_ticket_message','admin_set_ticket',
 'admin_review_kyc','admin_review_business','admin_review_ambassador','admin_refund','admin_run_reconciliation','admin_dashboard','admin_users','admin_set_user_status','admin_set_fee','admin_set_module_state','admin_pending_ops'];
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname = any(names) loop
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
-- la vue historique ne doit pas être lisible sans session
revoke all on v_my_transactions from anon;
grant select on v_my_transactions, wallet_balances to authenticated;

-- 5) Stockage privé
insert into storage.buckets(id,name,public) values('kyc','kyc',false),('support','support',false),('avatars','avatars',true) on conflict (id) do nothing;
drop policy if exists kyc_insert_own on storage.objects;
create policy kyc_insert_own on storage.objects for insert to authenticated with check (bucket_id='kyc' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists kyc_select_own on storage.objects;
create policy kyc_select_own on storage.objects for select to authenticated using (bucket_id='kyc' and ((storage.foldername(name))[1]=auth.uid()::text or is_admin()));
drop policy if exists support_insert_own on storage.objects;
create policy support_insert_own on storage.objects for insert to authenticated with check (bucket_id='support' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists support_select_own on storage.objects;
create policy support_select_own on storage.objects for select to authenticated using (bucket_id='support' and ((storage.foldername(name))[1]=auth.uid()::text or is_staff()));
drop policy if exists avatars_write_own on storage.objects;
create policy avatars_write_own on storage.objects for insert to authenticated with check (bucket_id='avatars' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists avatars_update_own on storage.objects;
create policy avatars_update_own on storage.objects for update to authenticated using (bucket_id='avatars' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists avatars_read on storage.objects;
create policy avatars_read on storage.objects for select using (bucket_id='avatars');

-- 6) Temps réel
do $$ begin
  begin alter publication supabase_realtime add table public.notifications; exception when others then null; end;
  begin alter publication supabase_realtime add table public.ledger_accounts; exception when others then null; end;
  begin alter publication supabase_realtime add table public.deposit_requests; exception when others then null; end;
end $$;

-- 7) Trigger de création de compte
drop trigger if exists on_auth_user_created on auth.users;
create or replace function handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
declare v_code text; v_ref uuid; c text;
begin
  insert into profiles(id,email,full_name,phone,referral_code,locale)
  values(new.id,new.email,coalesce(new.raw_user_meta_data->>'full_name',''),nullif(trim(new.raw_user_meta_data->>'phone'),''),gen_referral_code(),
         case when new.raw_user_meta_data->>'locale' in ('fr','ht','en') then new.raw_user_meta_data->>'locale' else 'fr' end);
  insert into user_roles(user_id,role) values(new.id,'user');
  foreach c in array array['HTG','USD'] loop perform create_wallet(new.id,c); end loop;
  insert into loyalty_accounts(user_id) values(new.id) on conflict do nothing;
  v_code := upper(nullif(trim(new.raw_user_meta_data->>'referral_code'),''));
  if v_code is not null then
    select id into v_ref from profiles where referral_code=v_code and id<>new.id;
    if v_ref is not null then
      update profiles set referred_by=v_ref where id=new.id;
      insert into referral_relationships(referrer_id,referee_id) values(v_ref,new.id) on conflict do nothing;
    end if;
  end if;
  perform notify(new.id,'account','Bienvenue sur KATKOB','Plus qu''un wallet. Complétez votre vérification d''identité pour débloquer plus de fonctions.');
  return new;
end $$;
revoke all on function handle_new_user() from public, anon, authenticated;
create trigger on_auth_user_created after insert on auth.users for each row execute function handle_new_user();
