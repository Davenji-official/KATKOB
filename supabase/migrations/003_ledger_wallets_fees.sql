-- KATKOB 003 — grand livre à double entrée, portefeuilles, frais, plafonds
create table if not exists ledger_accounts(
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('user','business','reserve','fees','commissions','provider_settlement','pending','refunds','cashback_pool')),
  owner_id uuid references profiles(id) on delete restrict,
  business_id uuid,
  currency text not null check (currency in ('HTG','USD')),
  balance numeric(20,4) not null default 0,
  reserved numeric(20,4) not null default 0,
  created_at timestamptz not null default now(),
  constraint chk_funds check (kind not in ('user','business') or (balance>=0 and reserved>=0 and balance-reserved>=0))
);
create unique index if not exists ux_acc_system on ledger_accounts(kind,currency) where owner_id is null and business_id is null;
create unique index if not exists ux_acc_user on ledger_accounts(owner_id,kind,currency) where owner_id is not null;
create unique index if not exists ux_acc_biz on ledger_accounts(business_id,currency) where business_id is not null;

create table if not exists wallets(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  currency text not null check (currency in ('HTG','USD')),
  account_id uuid not null unique references ledger_accounts(id),
  created_at timestamptz not null default now(),
  unique(user_id,currency)
);
create table if not exists wallet_accounts(  -- alias documentaire: comptes secondaires futurs
  id uuid primary key default gen_random_uuid(), wallet_id uuid references wallets(id) on delete cascade, label text, created_at timestamptz default now()
);

create table if not exists ledger_transactions(
  id uuid primary key default gen_random_uuid(),
  type text not null,
  status text not null default 'confirmee' check (status in ('initiee','en_attente','en_traitement','confirmee','echouee','annulee','remboursee','en_litige','en_verification')),
  reference text not null unique default ('KTK-'||upper(encode(gen_random_bytes(6),'hex'))),
  idempotency_key text unique,
  currency text not null, amount numeric(20,4) not null, fee numeric(20,4) not null default 0,
  initiator_id uuid references profiles(id), counterparty_id uuid references profiles(id),
  note text, metadata jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create table if not exists ledger_entries(
  id bigserial primary key,
  transaction_id uuid not null references ledger_transactions(id),
  account_id uuid not null references ledger_accounts(id),
  direction text not null check (direction in ('debit','credit')),
  amount numeric(20,4) not null check (amount>0),
  created_at timestamptz not null default now()
);
create index if not exists ix_entries_tx on ledger_entries(transaction_id);
create index if not exists ix_entries_acc on ledger_entries(account_id, created_at desc);
create index if not exists ix_ltx_initiator on ledger_transactions(initiator_id, created_at desc);
create index if not exists ix_ltx_counter on ledger_transactions(counterparty_id, created_at desc);

create or replace function forbid_mutation() returns trigger language plpgsql as $$ begin raise exception 'LEDGER_IMMUTABLE'; end $$;
drop trigger if exists trg_entries_immutable on ledger_entries;
create trigger trg_entries_immutable before update or delete on ledger_entries for each row execute function forbid_mutation();
drop trigger if exists trg_ltx_immutable on ledger_transactions;
create trigger trg_ltx_immutable before update or delete on ledger_transactions for each row execute function forbid_mutation();

create or replace function create_wallet(p_uid uuid,p_cur text) returns uuid language plpgsql security definer set search_path=public as $$
declare a uuid; w uuid;
begin
  select id into w from wallets where user_id=p_uid and currency=p_cur;
  if w is not null then return w; end if;
  insert into ledger_accounts(kind,owner_id,currency) values('user',p_uid,p_cur) returning id into a;
  insert into wallets(user_id,currency,account_id) values(p_uid,p_cur,a) returning id into w;
  return w;
end $$;

create or replace function sys_account(p_kind text,p_cur text) returns uuid language plpgsql security definer set search_path=public as $$
declare v uuid;
begin
  select id into v from ledger_accounts where kind=p_kind and currency=p_cur and owner_id is null and business_id is null;
  if v is null then
    insert into ledger_accounts(kind,currency) values(p_kind,p_cur) on conflict do nothing;
    select id into v from ledger_accounts where kind=p_kind and currency=p_cur and owner_id is null and business_id is null;
  end if;
  return v;
end $$;

create or replace function user_acc(p_uid uuid,p_cur text) returns uuid language sql stable security definer set search_path=public as
$$ select account_id from wallets where user_id=p_uid and currency=p_cur $$;

-- Écriture comptable atomique et équilibrée. p_entries: [{account,direction,amount}]
create or replace function ledger_post(p_type text,p_cur text,p_amount numeric,p_fee numeric,p_initiator uuid,p_counter uuid,p_note text,p_idem text,p_meta jsonb,p_entries jsonb) returns uuid
language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_deb numeric; v_cred numeric; r record; v_cur text;
begin
  if p_idem is not null then
    select id into v_id from ledger_transactions where idempotency_key=p_idem;
    if found then return v_id; end if;
  end if;
  select coalesce(sum((x->>'amount')::numeric) filter (where x->>'direction'='debit'),0),
         coalesce(sum((x->>'amount')::numeric) filter (where x->>'direction'='credit'),0)
    into v_deb,v_cred from jsonb_array_elements(p_entries) x;
  if v_deb<>v_cred or v_deb<=0 then raise exception 'ENTRIES_UNBALANCED'; end if;
  perform 1 from ledger_accounts where id in (select (x->>'account')::uuid from jsonb_array_elements(p_entries) x) order by id for update;
  insert into ledger_transactions(type,currency,amount,fee,initiator_id,counterparty_id,note,idempotency_key,metadata)
    values(p_type,p_cur,p_amount,coalesce(p_fee,0),p_initiator,p_counter,p_note,p_idem,coalesce(p_meta,'{}')) returning id into v_id;
  for r in select (x->>'account')::uuid acc, x->>'direction' dir, (x->>'amount')::numeric amt from jsonb_array_elements(p_entries) x loop
    select currency into v_cur from ledger_accounts where id=r.acc;
    if v_cur is distinct from p_cur then raise exception 'CURRENCY_MISMATCH'; end if;
    insert into ledger_entries(transaction_id,account_id,direction,amount) values(v_id,r.acc,r.dir,r.amt);
    update ledger_accounts set balance=balance+case when r.dir='credit' then r.amt else -r.amt end where id=r.acc;
  end loop;
  return v_id;
end $$;

create table if not exists fee_schedules(
  id uuid primary key default gen_random_uuid(),
  tx_type text not null, currency text,
  percent numeric(8,4) not null default 0, fixed numeric(20,4) not null default 0,
  min_fee numeric(20,4) not null default 0, max_fee numeric(20,4),
  active boolean not null default true, version int not null default 1,
  valid_from timestamptz not null default now(), created_by uuid, reason text
);
create table if not exists fee_schedule_versions(like fee_schedules including all);
create table if not exists transaction_fees(
  id bigserial primary key, transaction_id uuid references ledger_transactions(id), fee numeric(20,4), commission numeric(20,4), created_at timestamptz default now()
);

create or replace function quote_fee(p_type text,p_amount numeric,p_currency text) returns numeric
language plpgsql stable security definer set search_path=public as $$
declare f record; v numeric;
begin
  select * into f from fee_schedules where tx_type=p_type and active and (currency=p_currency or currency is null)
    order by (currency is not null) desc, version desc limit 1;
  if not found then return 0; end if;
  v := round(p_amount*f.percent/100 + f.fixed, 2);
  if v<f.min_fee then v:=f.min_fee; end if;
  if f.max_fee is not null and v>f.max_fee then v:=f.max_fee; end if;
  return v;
end $$;

create table if not exists tx_limits(
  kyc_level int not null, tx_type text not null, currency text not null,
  per_tx numeric(20,2) not null, per_day numeric(20,2) not null,
  primary key(kyc_level,tx_type,currency)
);
create or replace function enforce_limits(p_uid uuid,p_type text,p_amount numeric,p_cur text) returns void
language plpgsql security definer set search_path=public as $$
declare lvl int; l record; used numeric;
begin
  select kyc_level into lvl from profiles where id=p_uid;
  select * into l from tx_limits where kyc_level=lvl and tx_type=p_type and currency=p_cur;
  if not found then return; end if;
  if p_amount>l.per_tx then raise exception 'LIMIT_EXCEEDED'; end if;
  select coalesce(sum(amount),0) into used from ledger_transactions
    where initiator_id=p_uid and type=p_type and currency=p_cur and created_at>=date_trunc('day',now());
  select used+coalesce(sum(amount),0) into used from withdrawal_requests
    where p_type='withdrawal' and user_id=p_uid and currency=p_cur and status in ('en_attente','en_traitement') and created_at>=date_trunc('day',now());
  if used+p_amount>l.per_day then raise exception 'LIMIT_EXCEEDED'; end if;
end $$;

create or replace function fee_entries(p_fee numeric,p_com numeric,p_cur text) returns jsonb language sql security definer set search_path=public as $$
  select coalesce(jsonb_agg(e),'[]'::jsonb) from (
    select jsonb_build_object('account',sys_account('fees',p_cur),'direction','credit','amount',p_fee-p_com) e where p_fee-p_com>0
    union all
    select jsonb_build_object('account',sys_account('commissions',p_cur),'direction','credit','amount',p_com) where p_com>0
  ) s $$;

-- Vue historique de l'utilisateur connecté (filtrée par auth.uid())
create or replace view v_my_transactions as
select t.id, t.type, t.status, t.reference, t.currency, t.amount, t.fee, t.note, t.created_at, t.metadata,
       e.direction, e.amount as net_amount,
       case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end as other_id,
       (select p.full_name from profiles p where p.id=case when t.initiator_id=auth.uid() then t.counterparty_id else t.initiator_id end) as other_name
from ledger_entries e
join ledger_accounts a on a.id=e.account_id and a.kind='user' and a.owner_id=auth.uid()
join ledger_transactions t on t.id=e.transaction_id;
