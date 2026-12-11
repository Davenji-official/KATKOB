-- KATKOB 018 — CORRECTIF DU VRAI BUG de issuance_quote ("22P02 malformed array literal").
-- Cause: `reasons := reasons || 'INSUFFICIENT_FUNDS'` (text[] || littéral non typé) fait lire PostgreSQL le littéral comme un TABLEAU
-- -> erreur 22P02 dès qu'UNE raison de blocage existe (KYC, solde...). Présent depuis 010/012 (et recopié dans 017).
-- Correction: array_append(reasons, '...'::text). À exécuter sur le projet utilisé par l'app. Idempotent.

create or replace function issuance_quote(p_brand text,p_kind text default 'virtual') returns jsonb
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pf profiles; v_ck text; prog jsonb; n_created int; ordn int; rk text; pr card_pricing; v_fund numeric; v_rev numeric; v_total numeric; v_avail numeric; reasons text[]:='{}'; v_pending text;
begin
  if uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_kind<>'virtual' then raise exception 'INVALID_CARD_TYPE'; end if;
  select * into pf from profiles where id=uid; prog := card_program();
  if not (coalesce(prog->'available_brands','["visa"]'::jsonb) ? p_brand) then raise exception 'BRAND_UNAVAILABLE'; end if;
  select provider_status into v_ck from card_kyc_profiles where user_id=uid;
  if pf.status<>'active' then reasons := array_append(reasons,'ACCOUNT_RESTRICTED'::text); end if;
  if pf.kyc_status<>'verifie' or pf.kyc_level<1 then reasons := array_append(reasons,'KYC_REQUIRED'::text); end if;
  if coalesce(v_ck,'non_soumis')<>'approuve' then reasons := array_append(reasons,'CARD_KYC_REQUIRED'::text); end if;
  if coalesce((prog->>'creation_enabled')::boolean,true) is not true then reasons := array_append(reasons,'CREATION_DISABLED'::text); end if;
  select count(*) into n_created from cards where user_id=uid and kind=p_kind and status not in ('demandee','refusee');
  if (select count(*) from cards where user_id=uid and status not in ('demandee','refusee'))>=coalesce((prog->>'max_cards_per_user')::int,5) then reasons := array_append(reasons,'CARD_LIMIT_REACHED'::text); end if;
  select status into v_pending from card_issuance_requests where user_id=uid and status in ('paiement_reserve','creation_en_cours','creee','financement_en_cours','financement_echoue') order by created_at desc limit 1;
  if v_pending is not null then reasons := array_append(reasons,'REQUEST_IN_PROGRESS'::text); end if;
  ordn := n_created+1; rk := case ordn when 1 then 'first' when 2 then 'second' else 'additional' end;
  select * into pr from card_pricing where kind=p_kind and rank=rk and active and (brand=p_brand or brand is null) order by (brand is not null) desc, version desc limit 1;
  if not found then reasons := array_append(reasons,'NO_PRICING'::text); end if;
  select a.balance-a.reserved into v_avail from ledger_accounts a where a.id=user_acc(uid,'USD');
  v_fund := case when pr.id is not null and coalesce((prog->>'initial_funding_enabled')::boolean,true) then pr.initial_funding else 0 end;
  v_rev := case when pr.id is null then 0 else greatest(pr.creation_fee+pr.extra_fee-case when pr.funding_included then v_fund else 0 end,0) end;
  v_total := v_rev+v_fund;
  if pr.id is not null and coalesce(v_avail,0)<v_total then reasons := array_append(reasons,'INSUFFICIENT_FUNDS'::text); end if;
  return jsonb_build_object('eligible',coalesce(array_length(reasons,1),0)=0,'reasons',to_jsonb(reasons),'ordinal',ordn,'rank',rk,'brand',p_brand,'kind',p_kind,'currency','USD',
    'creation_fee',coalesce(pr.creation_fee,0),'extra_fee',coalesce(pr.extra_fee,0),'initial_funding',v_fund,'funding_included',coalesce(pr.funding_included,false),
    'revenue',v_rev,'total',v_total,'card_credit',v_fund,'wallet_balance',coalesce(v_avail,0),'wallet_after',coalesce(v_avail,0)-v_total,'missing',greatest(v_total-coalesce(v_avail,0),0),
    'pending_status',v_pending,'kyc_status',pf.kyc_status,'card_kyc_status',coalesce(v_ck,'non_soumis'),'kyc_level',pf.kyc_level);
end $$;

revoke all on function issuance_quote(text,text) from public, anon;
grant execute on function issuance_quote(text,text) to authenticated, service_role;
