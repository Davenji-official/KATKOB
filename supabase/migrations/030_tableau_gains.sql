create or replace function admin_gains(p_since timestamptz) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'revenus', (select coalesce(jsonb_agg(x),'[]') from (select type, currency, count(*) n, sum(fee) total from ledger_transactions
        where status='confirmee' and fee>0 and created_at>=p_since group by 1,2 order by 1) x),
    'volumes', (select coalesce(jsonb_agg(x),'[]') from (select type, currency, sum(amount) total from ledger_transactions
        where status='confirmee' and type in ('deposit','fx_leg','withdrawal','cashback','reward') and created_at>=p_since group by 1,2) x),
    'cartes', (select jsonb_build_object('n',count(*),'cout',coalesce(sum(provider_cost),0)) from card_issuance_requests where card_id is not null and created_at>=p_since),
    'recharges', (select jsonb_build_object('n',count(*),'total',coalesce(sum(amount),0)) from ledger_transactions
        where status='confirmee' and type='card_load' and idempotency_key like 'ctr:%' and created_at>=p_since),
    'parrains', (select coalesce(jsonb_agg(x),'[]') from (select currency, sum(amount) total from referral_commissions where status<>'annulee' and created_at>=p_since group by 1) x),
    'clients', (select coalesce(jsonb_agg(x),'[]') from (select currency, sum(balance) total from ledger_accounts where kind in ('user','business') group by 1) x),
    'dans_cartes', (select coalesce(sum(balance_confirmed),0) from cards));
end $$;
grant execute on function admin_gains(timestamptz) to authenticated;
