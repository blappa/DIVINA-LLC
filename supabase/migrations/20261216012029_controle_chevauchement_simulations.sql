create extension if not exists btree_gist with schema extensions;

create table app_private.simulations_periodes_articles (
  simulation_id uuid not null references public.simulations_objectif(id) on delete cascade,
  code text not null,
  groupe_id uuid not null,
  periode daterange not null,
  primary key (simulation_id, code),
  constraint simulations_article_groupe_periode_exclusion exclude using gist (
    groupe_id extensions.gist_uuid_ops with =,
    code extensions.gist_text_ops with =,
    periode with &&
  ) deferrable initially immediate
);

revoke all on app_private.simulations_periodes_articles from public, anon, authenticated;

insert into app_private.simulations_periodes_articles (simulation_id, code, groupe_id, periode)
select s.id, l.code, s.groupe_id, pg_catalog.daterange(s.debut, s.fin, '[]')
from public.simulations_objectif s
join public.simulations_objectif_lignes l on l.simulation_id = s.id
where s.groupe_id is not null and s.annulee_le is null;

create function app_private.synchroniser_periode_article_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
begin
  if tg_op in ('UPDATE', 'DELETE') then
    delete from app_private.simulations_periodes_articles
    where simulation_id = old.simulation_id and code = old.code;
  end if;

  if tg_op in ('INSERT', 'UPDATE') then
    select * into v_simulation from public.simulations_objectif
    where id = new.simulation_id for share;
    if not found then
      raise exception using errcode = '23503', message = 'Simulation introuvable';
    end if;
    if v_simulation.groupe_id is not null and v_simulation.annulee_le is null then
      insert into app_private.simulations_periodes_articles (
        simulation_id, code, groupe_id, periode
      ) values (
        new.simulation_id, new.code, v_simulation.groupe_id,
        pg_catalog.daterange(v_simulation.debut, v_simulation.fin, '[]')
      );
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
exception when exclusion_violation then
  raise exception using errcode = '23P01',
    message = 'Une simulation du même groupe contient déjà cet article sur cette période.';
end
$function$;
revoke all on function app_private.synchroniser_periode_article_simulation()
  from public, anon, authenticated;

create trigger synchroniser_periode_article_simulation
after insert or update of simulation_id, code or delete
on public.simulations_objectif_lignes
for each row execute function app_private.synchroniser_periode_article_simulation();

create function app_private.synchroniser_periodes_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  delete from app_private.simulations_periodes_articles where simulation_id = new.id;
  if new.groupe_id is not null and new.annulee_le is null then
    insert into app_private.simulations_periodes_articles (simulation_id, code, groupe_id, periode)
    select new.id, l.code, new.groupe_id, pg_catalog.daterange(new.debut, new.fin, '[]')
    from public.simulations_objectif_lignes l where l.simulation_id = new.id;
  end if;
  return new;
exception when exclusion_violation then
  raise exception using errcode = '23P01',
    message = 'Une simulation du même groupe contient déjà cet article sur cette période.';
end
$function$;
revoke all on function app_private.synchroniser_periodes_simulation()
  from public, anon, authenticated;

create trigger synchroniser_periodes_simulation
after update of groupe_id, debut, fin, annulee_le on public.simulations_objectif
for each row
when (old.groupe_id is distinct from new.groupe_id
  or old.debut is distinct from new.debut or old.fin is distinct from new.fin
  or old.annulee_le is distinct from new.annulee_le)
execute function app_private.synchroniser_periodes_simulation();

create function public.enregistrer_simulation_avec_groupe(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb, p_criteres jsonb, p_groupe_id uuid,
  p_frequence text, p_suivre boolean
)
returns uuid language plpgsql security invoker set search_path = ''
as $function$
declare
  v_id uuid;
  v_objectif_id uuid := p_objectif_id;
begin
  if v_objectif_id is null then
    v_objectif_id := (public.creer_objectif_ca(
      p_montant_cible, p_debut, p_fin, p_frequence, p_suivre
    ) ->> 'id')::uuid;
  end if;
  if p_criteres is null then
    v_id := public.enregistrer_simulation_objectif(
      v_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
      p_revenu_prevu_total, p_quantite_totale, p_lignes
    );
  else
    v_id := public.enregistrer_simulation_avec_criteres(
      v_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
      p_revenu_prevu_total, p_quantite_totale, p_lignes, p_criteres
    );
  end if;
  if p_groupe_id is not null then
    perform public.definir_groupe_simulation(v_id, p_groupe_id);
  end if;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_simulation_avec_groupe(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_avec_groupe(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) to authenticated;