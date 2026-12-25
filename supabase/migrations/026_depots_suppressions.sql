alter table deposit_requests drop constraint if exists deposit_requests_provider_check;
alter table deposit_requests add constraint deposit_requests_provider_check check (provider in ('moncash','natcash','kashpaw','carte','all'));
do $m$
declare f record; d text;
begin
  for f in select oid from pg_proc where proname='request_deposit' and pronamespace='public'::regnamespace loop
    d := pg_get_functiondef(f.oid);
    d := replace(d,$a$p_provider not in ('moncash','natcash')$a$,$b$p_provider not in ('moncash','natcash','kashpaw','carte','all')$b$);
    d := replace(d,'quote_conversion(p_provider,',$b$quote_conversion(case when p_provider='natcash' then 'natcash' else 'moncash' end,$b$);
    execute d;
  end loop;
end $m$;

alter table notifications add column if not exists hidden_at timestamptz;
drop policy if exists hide_cleared on notifications;
create policy hide_cleared on notifications as restrictive for select using (hidden_at is null or (is_admin() and user_id<>auth.uid()));
create or replace function clear_my_notifications() returns void language sql security definer set search_path=public as
$$ update notifications set hidden_at=now(), read=true where user_id=auth.uid() and hidden_at is null $$;

create table if not exists ui_cleared(user_id uuid primary key references profiles(id) on delete cascade, history_at timestamptz not null);
alter table ui_cleared enable row level security;
drop policy if exists own_read on ui_cleared;
create policy own_read on ui_cleared for select using (user_id=auth.uid() or is_admin());
grant select on ui_cleared to authenticated;
create or replace function clear_my_history() returns void language sql security definer set search_path=public as
$$ insert into ui_cleared values(auth.uid(),now()) on conflict (user_id) do update set history_at=now() $$;

create or replace function admin_delete_kyc(p_kyc uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb;
begin
  if not is_admin() then raise exception 'FORBIDDEN'; end if;
  select coalesce(jsonb_agg(d.storage_path),'[]') into v from kyc_documents d where d.kyc_id=p_kyc
    and not exists(select 1 from kyc_documents o where o.storage_path=d.storage_path and o.kyc_id<>p_kyc);
  delete from kyc_documents where kyc_id=p_kyc;
  delete from user_kyc where id=p_kyc;
  perform audit('delete_kyc','user_kyc',p_kyc::text,p_reason);
  return v;
end $$;
grant execute on function clear_my_notifications(), clear_my_history(), admin_delete_kyc(uuid,text) to authenticated;
drop policy if exists kyc_admin_delete on storage.objects;
create policy kyc_admin_delete on storage.objects for delete using (bucket_id='kyc' and public.is_admin());
