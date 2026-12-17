create or replace function public.modifier_sous_bon_fournisseur(
  p_sous_bon_id uuid,
  p_version timestamptz,
  p_lignes jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_parent public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_parent_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_source public.commandes_fournisseurs_lignes%rowtype;
  v_item jsonb;
  v_lignes_modifiees jsonb := '[]'::jsonb;
  v_item_modifie jsonb;
  v_id uuid;
  v_source_id uuid;
  v_code text;
  v_quantite integer;
  v_quantite_actuelle integer;
  v_delta bigint;
  v_restant bigint;
  v_prix numeric;
  v_regle numeric;
  v_protege bigint;
  v_total_fcfa numeric;
  v_total_devise numeric;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array'
    or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023',
      message = 'Un sous-bon doit garder au moins un article; annulez-le pour tout réintégrer';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_lignes) i(value)
    group by nullif(btrim(i.value ->> 'code'), '')
    having nullif(btrim(i.value ->> 'code'), '') is null or count(*) > 1
  ) or exists (
    select 1
    from jsonb_array_elements(p_lignes) i(value)
    where nullif(i.value ->> 'id', '') is not null
    group by i.value ->> 'id'
    having count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Article ou ligne du sous-bon dupliqué';
  end if;

  select * into v_bon
  from public.commandes_fournisseurs
  where id = p_sous_bon_id;
  if not found or v_bon.bon_principal_id is null then
    raise exception using errcode = 'P0002', message = 'Sous-bon introuvable';
  end if;
  select * into v_parent
  from public.commandes_fournisseurs
  where id = v_bon.bon_principal_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon parent introuvable';
  end if;
  select * into v_bon
  from public.commandes_fournisseurs
  where id = p_sous_bon_id
  for update;
  if v_bon.archive_le is not null or v_bon.supprime_le is not null
    or v_bon.statut in ('ANNULEE', 'RECUE') then
    raise exception using errcode = '55000',
      message = 'Ce sous-bon ne peut plus être modifié';
  end if;
  if v_parent.archive_le is not null or v_parent.supprime_le is not null
    or v_parent.statut in ('ANNULEE', 'RECUE') then
    raise exception using errcode = '55000',
      message = 'Le bon parent ne permet plus de modifier ce sous-bon';
  end if;
  if v_parent.payee or v_bon.payee then
    raise exception using errcode = '55000',
      message = 'Le sous-bon est entièrement payé; retournez un règlement avant toute modification';
  end if;
  if p_version is null or p_version is distinct from v_bon.updated_at then
    raise exception using errcode = '55000',
      message = 'Le sous-bon a changé. Actualisez-le avant de le modifier';
  end if;

  for v_ligne in
    select * from public.commandes_fournisseurs_lignes
    where commande_id = p_sous_bon_id
    order by id
    for update
  loop
    select i.value into v_item
    from jsonb_array_elements(p_lignes) i(value)
    where i.value ->> 'id' = v_ligne.id::text
    limit 1;
    if v_item is null then
      v_quantite := 0;
    else
      if coalesce(v_item ->> 'quantite', '') !~ '^[0-9]{1,10}$'
        or (v_item ->> 'quantite')::bigint > 2147483647
        or btrim(v_item ->> 'code') is distinct from v_ligne.code
        or coalesce(v_item ->> 'prix_devise', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
        or (v_item ->> 'prix_devise')::numeric
          is distinct from coalesce(v_ligne.prix_devise, v_ligne.prix_achat) then
        raise exception using errcode = '22023',
          message = 'Code, quantité ou prix du sous-bon invalide';
      end if;
      v_quantite := (v_item ->> 'quantite')::integer;
    end if;

    v_regle := app_private.montant_regle_ligne(v_ligne.id);
    v_prix := coalesce(v_ligne.prix_devise, v_ligne.prix_achat);
    v_protege := greatest(
      v_ligne.qte_recue::bigint,
      case when v_regle > 0 and v_prix > 0
        then ceil(v_regle / v_prix)::bigint else 0 end
    );
    if v_quantite < v_protege
      or (v_quantite < v_ligne.qte_commandee and v_regle > 0) then
      raise exception using errcode = '55000',
        message = 'Retournez le règlement de cet article avant de le retirer ou de réduire sa quantité';
    end if;

    v_delta := v_ligne.qte_commandee::bigint - v_quantite;
    if v_delta > 0 then
      select * into v_parent_ligne
      from public.commandes_fournisseurs_lignes
      where commande_id = v_parent.id
        and article_id = v_ligne.article_id
      for update;
      if found then
        if v_parent_ligne.code is distinct from v_ligne.code
          or v_parent_ligne.prix_achat is distinct from v_ligne.prix_achat
          or v_parent_ligne.prix_devise is distinct from v_ligne.prix_devise then
          raise exception using errcode = '22023',
            message = 'Le prix de l’article diffère de celui du bon parent';
        end if;
        if v_parent_ligne.qte_commandee::bigint + v_delta > 2147483647 then
          raise exception using errcode = '22003',
            message = 'Quantité réintégrée trop élevée';
        end if;
        update public.commandes_fournisseurs_lignes
        set qte_commandee = qte_commandee + v_delta::integer
        where id = v_parent_ligne.id;
      else
        insert into public.commandes_fournisseurs_lignes(
          commande_id, article_id, code, produit, qte_commandee, qte_recue,
          prix_achat, prix_devise, photo_commande_url
        ) values (
          v_parent.id, v_ligne.article_id, v_ligne.code, v_ligne.produit,
          v_delta::integer, 0, v_ligne.prix_achat, v_ligne.prix_devise,
          v_ligne.photo_commande_url
        );
      end if;
    end if;
  end loop;

  for v_item in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_item) is distinct from 'object'
      or coalesce(v_item ->> 'quantite', '') !~ '^[0-9]{1,10}$'
      or (v_item ->> 'quantite')::bigint not between 1 and 2147483647
      or coalesce(v_item ->> 'prix_devise', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
      raise exception using errcode = '22023',
        message = 'Article, quantité ou prix invalide';
    end if;
    v_id := nullif(v_item ->> 'id', '')::uuid;
    v_source_id := nullif(v_item ->> 'source_parent_line_id', '')::uuid;
    v_code := btrim(v_item ->> 'code');
    v_quantite := (v_item ->> 'quantite')::integer;
    v_prix := (v_item ->> 'prix_devise')::numeric;
    if v_code is null or v_code = '' or v_prix > 1000000000000
      or (v_bon.devise = 'FCFA' and v_prix <> trunc(v_prix)) then
      raise exception using errcode = '22023',
        message = 'Article, quantité ou prix invalide';
    end if;

    if v_id is not null then
      select * into v_ligne
      from public.commandes_fournisseurs_lignes
      where id = v_id and commande_id = p_sous_bon_id
      for update;
      if not found or v_ligne.code is distinct from v_code
        or v_prix is distinct from coalesce(v_ligne.prix_devise, v_ligne.prix_achat) then
        raise exception using errcode = '22023',
          message = 'Ligne ou prix du sous-bon invalide';
      end if;
      v_quantite_actuelle := v_ligne.qte_commandee;
    else
      v_quantite_actuelle := 0;
    end if;
    v_delta := v_quantite::bigint - v_quantite_actuelle;

    if v_delta > 0 then
      if v_source_id is null then
        raise exception using errcode = '22023',
          message = 'Ajoutez les unités depuis les articles disponibles du bon parent';
      end if;
      select * into v_source
      from public.commandes_fournisseurs_lignes
      where id = v_source_id and commande_id = v_parent.id
      for update;
      if not found or v_source.code is distinct from v_code
        or v_prix is distinct from coalesce(v_source.prix_devise, v_source.prix_achat)
        or (v_id is not null and v_source.article_id is distinct from v_ligne.article_id) then
        raise exception using errcode = '22023',
          message = 'Article indisponible dans le bon parent';
      end if;
      v_regle := app_private.montant_regle_ligne(v_source.id);
      v_protege := greatest(
        v_source.qte_recue::bigint,
        case when v_regle > 0 and coalesce(v_source.prix_devise, v_source.prix_achat) > 0
          then ceil(v_regle / coalesce(v_source.prix_devise, v_source.prix_achat))::bigint
          else 0 end
      );
      if v_delta > v_source.qte_commandee::bigint - v_protege then
        raise exception using errcode = '22023',
          message = 'La quantité dépasse les unités disponibles du bon parent';
      end if;
      v_restant := v_source.qte_commandee::bigint - v_delta;
      if v_restant = 0 then
        delete from public.commandes_fournisseurs_lignes
        where id = v_source.id;
      else
        update public.commandes_fournisseurs_lignes
        set qte_commandee = v_restant::integer
        where id = v_source.id;
      end if;
    elsif v_id is null then
      raise exception using errcode = '22023',
        message = 'Sélectionnez un article disponible du bon parent';
    end if;

    if v_id is null then
      insert into public.commandes_fournisseurs_lignes(
        commande_id, article_id, code, produit, qte_commandee, qte_recue,
        prix_achat, prix_devise, photo_commande_url
      ) values (
        v_bon.id, v_source.article_id, v_source.code, v_source.produit,
        v_quantite, 0, v_source.prix_achat, v_source.prix_devise,
        v_source.photo_commande_url
      )
      returning id into v_id;
      v_item_modifie := (v_item - 'source_parent_line_id' - 'nouvelle_ligne')
        || jsonb_build_object('id', v_id::text);
      v_lignes_modifiees := v_lignes_modifiees || jsonb_build_array(v_item_modifie);
    else
      v_lignes_modifiees := v_lignes_modifiees
        || jsonb_build_array(v_item - 'source_parent_line_id');
    end if;
  end loop;

  select coalesce(sum(l.qte_commandee::bigint * l.prix_achat), 0),
    coalesce(sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)), 0)
  into v_total_fcfa, v_total_devise
  from public.commandes_fournisseurs_lignes l
  where l.commande_id = v_parent.id;
  if v_total_fcfa > 2147483647 then
    raise exception using errcode = '22003', message = 'Total du bon parent trop élevé';
  end if;
  update public.commandes_fournisseurs
  set total = v_total_fcfa::integer,
    total_devise = v_total_devise,
    updated_at = clock_timestamp()
  where id = v_parent.id;

  perform public.modifier_bon_fournisseur(
    p_sous_bon_id, p_version, v_lignes_modifiees
  );
end
$function$;

revoke all on function public.modifier_sous_bon_fournisseur(uuid, timestamptz, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_sous_bon_fournisseur(uuid, timestamptz, jsonb)
  to authenticated;