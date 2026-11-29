-- KATKOB 007 — notifications, support, administration, rapprochement
create table if not exists notifications(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade,
  type text not null, title text not null, body text, data jsonb default '{}', read boolean not null default false, created_at timestamptz not null default now()
);
create index if not exists ix_notif_user on notifications(user_id,created_at desc);
create table if not exists announcements(id uuid primary key default gen_random_uuid(), title text not null, body text, active boolean default true, created_at timestamptz default now());

create or replace function notify(p_uid uuid,p_type text,p_title text,p_body text) returns void language sql security definer set search_path=public as
$$ insert into notifications(user_id,type,title,body) values(p_uid,p_type,p_title,p_body) $$;
create or replace function mark_notifications_read() returns void language sql security definer set search_path=public as
$$ update notifications set read=true where user_id=auth.uid() and not read $$;

create table if not exists support_tickets(
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id) on delete cascade, subject text not null, category text not null default 'general',
  priority text not null default 'normale' check (priority in ('basse','normale','haute','urgente')),
  status text not null default 'ouvert' check (status in ('ouvert','en_cours','en_attente_client','resolu','escalade')), created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists support_messages(
  id uuid primary key default gen_random_uuid(), ticket_id uuid not null references support_tickets(id) on delete cascade, sender_id uuid not null references profiles(id),
  body text, attachment_path text, is_staff boolean not null default false, created_at timestamptz not null default now()
);
create or replace function create_ticket(p_subject text,p_category text,p_body text) returns uuid language plpgsql security definer set search_path=public as $$
declare t uuid;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into support_tickets(user_id,subject,category) values(auth.uid(),p_subject,coalesce(p_category,'general')) returning id into t;
  insert into support_messages(ticket_id,sender_id,body) values(t,auth.uid(),p_body);
  return t;
end $$;
create or replace function add_ticket_message(p_ticket uuid,p_body text,p_attachment text default null) returns void language plpgsql security definer set search_path=public as $$
declare t support_tickets; st boolean:=is_staff();
begin
  select * into t from support_tickets where id=p_ticket;
  if not found or (t.user_id<>auth.uid() and not st) then raise exception 'FORBIDDEN'; end if;
  insert into support_messages(ticket_id,sender_id,body,attachment_path,is_staff) values(p_ticket,auth.uid(),p_body,p_attachment,st);
  update support_tickets set updated_at=now(), status=case when st then 'en_attente_client' else 'ouvert' end where id=p_ticket;
  if st then perform notify(t.user_id,'support','Réponse du support',t.subject); end if;
end $$;
create or replace function admin_set_ticket(p_ticket uuid,p_status text,p_priority text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_staff() then raise exception 'FORBIDDEN'; end if;
  update support_tickets set status=coalesce(p_status,status), priority=coalesce(p_priority,priority), updated_at=now() where id=p_ticket;
end $$;

create table if not exists reconciliations(
  id uuid primary key default gen_random_uuid(), run_by uuid, ok boolean not null, issues jsonb not null default '[]', created_at timestamptz default now()
);

create or replace function ledger_integrity_check() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare issues jsonb:='[]'; r record;
begin
  for r in select transaction_id, sum(case direction when 'debit' then amount else -amount end) d from ledger_entries group by 1 having sum(case direction when 'debit' then amount else -amount end)<>0 loop
    issues := issues || jsonb_build_object('issue','TX_UNBALANCED','tx',r.transaction_id,'diff',r.d);
  end loop;
  for r in select a.id, a.balance, coalesce(sum(case e.direction when 'credit' then e.amount else -e.amount end),0) s from ledger_accounts a left join ledger_entries e on e.account_id=a.id group by a.id having a.balance<>coalesce(sum(case e.direction when 'credit' then e.amount else -e.amount end),0) loop
    issues := issues || jsonb_build_object('issue','BALANCE_MISMATCH','account',r.id,'balance',r.balance,'entries',r.s);
  end loop;
  for r in select id from ledger_accounts where kind in ('user','business') and reserved<0 loop
    issues := issues || jsonb_build_object('issue','NEGATIVE_RESERVED','account',r.id);
  end loop;
  for r in select reference from deposit_requests where status in ('initiee','en_attente','en_traitement') and created_at<now()-interval '1 hour' loop
    issues := issues || jsonb_build_object('issue','DEPOSIT_STALE','reference',r.reference);
  end loop;
  for r in select reference from withdrawal_requests where status in ('en_attente','en_traitement') and created_at<now()-interval '1 hour' loop
    issues := issues || jsonb_build_object('issue','WITHDRAWAL_STALE','reference',r.reference);
  end loop;
  return issues;
end $$;

create or replace function admin_run_reconciliation() returns jsonb language plpgsql security definer set search_path=public as $$
declare i jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  i := ledger_integrity_check();
  insert into reconciliations(run_by,ok,issues) values(auth.uid(),jsonb_array_length(i)=0,i);
  perform audit('reconciliation','system',null,null,jsonb_build_object('issues',jsonb_array_length(i)));
  return i;
end $$;

create or replace function admin_dashboard() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'users',(select count(*) from profiles),
    'users_30d',(select count(*) from profiles where created_at>now()-interval '30 days'),
    'active_30d',(select count(distinct initiator_id) from ledger_transactions where created_at>now()-interval '30 days'),
    'kyc_pending',(select count(*) from user_kyc where status='en_cours'),
    'restricted',(select count(*) from profiles where status<>'active'),
    'businesses',(select count(*) from businesses),
    'businesses_pending',(select count(*) from businesses where status='en_verification'),
    'cards',(select count(*) from cards),
    'tickets_open',(select count(*) from support_tickets where status in ('ouvert','en_cours','escalade')),
    'pending_deposits',(select count(*) from deposit_requests where status in ('initiee','en_attente','en_traitement')),
    'pending_withdrawals',(select count(*) from withdrawal_requests where status in ('en_attente','en_traitement')),
    'volume_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from ledger_transactions where created_at>now()-interval '30 days' and type in ('transfer','deposit','withdrawal','merchant_payment') group by 1) q),
    'fees_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(fee) v from ledger_transactions where created_at>now()-interval '30 days' group by 1) q),
    'commissions_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from referral_commissions where created_at>now()-interval '30 days' and status<>'annulee' group by 1) q),
    'cashback_30d',(select coalesce(jsonb_object_agg(currency,v),'{}') from (select currency,sum(amount) v from cashback_transactions where created_at>now()-interval '30 days' and status='creditee' group by 1) q)
  );
end $$;

create or replace function admin_users(p_search text,p_limit int default 30) returns setof profiles language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return query select * from profiles where p_search is null or p_search='' or lower(email) like '%'||lower(p_search)||'%' or phone like '%'||p_search||'%' or lower(full_name) like '%'||lower(p_search)||'%' order by created_at desc limit least(p_limit,100);
end $$;
create or replace function admin_set_user_status(p_user uuid,p_status text,p_reason text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  update profiles set status=p_status, updated_at=now() where id=p_user;
  perform notify(p_user,'account','Statut du compte','Votre compte est maintenant: '||p_status);
  perform audit('user_status','profiles',p_user::text,p_reason,jsonb_build_object('status',p_status));
end $$;
create or replace function admin_set_fee(p_type text,p_currency text,p_percent numeric,p_fixed numeric,p_min numeric,p_max numeric,p_reason text) returns void language plpgsql security definer set search_path=public as $$
declare v int;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'REASON_REQUIRED'; end if;
  select coalesce(max(version),0)+1 into v from fee_schedules where tx_type=p_type and currency is not distinct from p_currency;
  update fee_schedules set active=false where tx_type=p_type and currency is not distinct from p_currency and active;
  insert into fee_schedules(tx_type,currency,percent,fixed,min_fee,max_fee,version,created_by,reason) values(p_type,p_currency,p_percent,p_fixed,p_min,p_max,v,auth.uid(),p_reason);
  perform audit('fee_change','fee_schedules',p_type||':'||coalesce(p_currency,'*'),p_reason,jsonb_build_object('percent',p_percent,'fixed',p_fixed,'version',v));
end $$;
create or replace function admin_set_module_state(p_module text,p_state text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  if p_state not in ('operationnel','configuration_requise','indisponible') then raise exception 'INVALID_STATE'; end if;
  update application_settings set value=jsonb_set(value,array[p_module],to_jsonb(p_state)), updated_at=now() where key='modules_state';
  perform audit('module_state','application_settings',p_module,null,jsonb_build_object('state',p_state));
end $$;
create or replace function admin_pending_ops() returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
   'deposits',(select coalesce(jsonb_agg(to_jsonb(d)),'[]') from (select reference,provider,amount,currency,status,created_at from deposit_requests where status in ('initiee','en_attente','en_traitement') order by created_at limit 50) d),
   'withdrawals',(select coalesce(jsonb_agg(to_jsonb(w)),'[]') from (select reference,provider,amount,currency,status,created_at from withdrawal_requests where status in ('en_attente','en_traitement') order by created_at limit 50) w),
   'orders',(select coalesce(jsonb_agg(to_jsonb(o)),'[]') from (select reference,kind,provider,amount,currency,status,created_at from service_orders where status in ('en_attente','en_traitement') order by created_at limit 50) o));
end $$;
