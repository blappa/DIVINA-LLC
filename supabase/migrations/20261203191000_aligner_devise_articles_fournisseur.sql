-- Changer la localisation d'un fournisseur aligne la devise des prix d'achat de ses articles.
create or replace function app_private.aligner_prix_articles_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_taux numeric;
begin
  if new.localisation is not distinct from old.localisation or new.localisation is null then
    return new;
  end if;
  select taux into v_taux from app_private.taux_change_usd where id;
  if v_taux is null or v_taux <= 0 then
    return new;
  end if;
  if new.localisation = 'ETRANGER' then
    update public.articles
    set prix_achat_usd = round(prix_achat / v_taux, 6), updated_at = now()
    where fournisseur_id = new.id and prix_achat_usd is null
      and round(prix_achat / v_taux, 6) < 1000000000000;
  else
    update public.articles
    set prix_achat = round(prix_achat_usd * v_taux)::integer, updated_at = now()
    where fournisseur_id = new.id and prix_achat_usd is not null
      and round(prix_achat_usd * v_taux) <= 2147483647;
  end if;
  return new;
end
$function$;
revoke all on function app_private.aligner_prix_articles_fournisseur()
  from public, anon, authenticated;

drop trigger if exists aligner_prix_articles_fournisseur on public.fournisseurs;
create trigger aligner_prix_articles_fournisseur
  after update of localisation on public.fournisseurs
  for each row execute function app_private.aligner_prix_articles_fournisseur();
