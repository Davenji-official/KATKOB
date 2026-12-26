-- Parrainage: commissions uniquement sur les retraits confirmés (écritures de type 'withdrawal')
create or replace function referral_record(p_tx uuid,p_payer uuid,p_fee numeric,p_cur text) returns void language plpgsql security definer set search_path=public as $$
declare r record;
begin
  if not exists(select 1 from ledger_transactions where id=p_tx and type='withdrawal' and status='confirmee') then return; end if;
  for r in select * from referral_plan(p_payer,p_fee) where amount>0 loop
    insert into referral_commissions(tx_id,beneficiary_id,payer_id,level,rate,amount,currency) values(p_tx,r.beneficiary,p_payer,r.lvl,r.rate,r.amount,p_cur);
  end loop;
end $$;
