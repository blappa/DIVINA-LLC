alter table public.tresorerie_mouvements
  add column cle_operation uuid;

create unique index tresorerie_mouvements_cle_operation_unique
  on public.tresorerie_mouvements (cle_operation)
  where cle_operation is not null;

create function public.enregistrer_mouvement_tresorerie_idempotent(
  p_cle_operation uuid,
  p_type text,
  p_montant bigint,
  p_compte_source_type text,
  p_compte_dest_type text,
  p_description text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_source text := case when p_compte_source_type = 'ESPECES' then 'ESPECE'
                        else p_compte_source_type end;
  v_dest text := case when p_compte_dest_type = 'ESPECES' then 'ESPECE'
                      else p_compte_dest_type end;
  v_existant public.tresorerie_mouvements%rowtype;
  v_id uuid;
  v_nombre integer;
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and e.role = 'PROPRIETAIRE'
  ) then
    raise exception using errcode = '42501',
      message = 'Seul un propriétaire actif peut enregistrer des mouvements';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_type is null or p_type not in ('VERSEMENT', 'RETRAIT', 'TRANSFERT')
    or p_description is null then
    raise exception using errcode = '22023', message = 'Mouvement invalide';
  end if;
  if (p_type = 'VERSEMENT' and (v_source is not null or v_dest is null))
    or (p_type = 'RETRAIT' and (v_source is null or v_dest is not null))
    or (p_type = 'TRANSFERT' and
      (v_source is null or v_dest is null or v_source = v_dest))
    or (v_source is not null and v_source not in ('ESPECE', 'MOMO'))
    or (v_dest is not null and v_dest not in ('ESPECE', 'MOMO')) then
    raise exception using errcode = '22023', message = 'Comptes du mouvement invalides';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_cle_operation::text, 0)
  );
  select * into v_existant from public.tresorerie_mouvements
  where cle_operation = p_cle_operation;
  if found then
    if v_existant.cree_par is distinct from auth.uid()
      or v_existant.type is distinct from p_type
      or v_existant.montant is distinct from p_montant
      or v_existant.compte_source_type is distinct from v_source
      or v_existant.compte_dest_type is distinct from v_dest
      or v_existant.description is distinct from p_description then
      raise exception using errcode = '22023',
        message = 'Cette clé correspond déjà à un autre mouvement';
    end if;
    return v_existant.id;
  end if;

  perform id from public.tresorerie_comptes
  where type in (v_source, v_dest)
  order by id for update;
  select count(*) into v_nombre from public.tresorerie_comptes
  where type in (v_source, v_dest);
  if v_nombre <> (case when p_type = 'TRANSFERT' then 2 else 1 end) then
    raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable';
  end if;

  if v_source is not null then
    update public.tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = v_source;
    if not found then
      raise exception 'Le débit du compte a échoué';
    end if;
  end if;
  if v_dest is not null then
    update public.tresorerie_comptes
    set solde = solde + p_montant, updated_at = now()
    where type = v_dest;
    if not found then
      raise exception 'Le crédit du compte a échoué';
    end if;
  end if;
  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description,
    cree_par, cle_operation
  ) values (
    p_type, p_montant, v_source, v_dest, p_description,
    auth.uid(), p_cle_operation
  ) returning id into v_id;
  return v_id;
end
$function$;

revoke all on function public.enregistrer_mouvement_tresorerie_idempotent(uuid, text, bigint, text, text, text)
  from public, anon, authenticated;
grant execute on function public.enregistrer_mouvement_tresorerie_idempotent(uuid, text, bigint, text, text, text)
  to authenticated;

revoke all on function public.enregistrer_mouvement_tresorerie(text, bigint, text, text, text)
  from public, anon, authenticated;
revoke all on function public.enregistrer_mouvement_tresorerie(uuid, uuid, numeric, text, text)
  from public, anon, authenticated;
revoke all on function public.enregistrer_mouvement_tresorerie_v2(uuid, uuid, numeric, text, text)
  from public, anon, authenticated;
revoke all on function public.recalculer_tous_soldes()
  from public, anon, authenticated;
revoke all on function public.recalculer_soldes_comptes()
  from public, anon, authenticated;
revoke all on function public.initialiser_comptes_tresorerie()
  from public, anon, authenticated;
revoke insert, update, delete, truncate on public.tresorerie_mouvements, public.tresorerie_comptes
  from public, anon, authenticated;