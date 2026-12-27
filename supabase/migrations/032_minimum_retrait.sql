create or replace function check_min_withdrawal() returns trigger language plpgsql as $$
begin
  if coalesce(new.source_currency,new.currency)='USD' then
    if coalesce(new.source_amount,new.amount)<1 then raise exception 'Le retrait minimum est de 1 USD'; end if;
  elsif new.currency='HTG' and new.amount<75 then raise exception 'Le retrait minimum est de 75 HTG';
  end if;
  return new;
end $$;
drop trigger if exists min_withdrawal on withdrawal_requests;
create trigger min_withdrawal before insert on withdrawal_requests for each row execute function check_min_withdrawal();
