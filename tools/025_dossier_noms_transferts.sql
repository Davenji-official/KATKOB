-- 1) Impression du dossier : pgcrypto est dans le schéma extensions
alter function admin_dossier_token(uuid) set search_path = public, extensions;

-- 2) Noms dans les notifications de transfert
do $mig$
declare d text; a text := $a$'Vous avez reçu '||p_amount||' '||p_currency$a$; b text := $b$'Envoyé: '||p_amount||' '||p_currency$b$;
begin
  d := pg_get_functiondef('transfer_funds(text,numeric,text,text,text)'::regprocedure);
  if position(a in d)=0 or position(b in d)=0 then raise notice 'transfer_funds déjà modifiée ou différente'; return; end if;
  d := replace(d,a, a||$x$||' de '||coalesce((select coalesce(nullif(full_name,''),username) from profiles where id=uid),'un utilisateur KATKOB')$x$);
  d := replace(d,b, b||$x$||' à '||coalesce((select coalesce(nullif(full_name,''),username) from profiles where id=rid),'un utilisateur KATKOB')$x$);
  execute d;
end $mig$;
