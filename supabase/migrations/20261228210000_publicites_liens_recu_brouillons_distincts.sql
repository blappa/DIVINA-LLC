-- Receipt-linked publicity submissions stay separate drafts; manual publicity drafts still replace by phone.

create or replace function public.envoyer_demande_publicitaire(
  p_jeton text, p_cle_soumission uuid, p_lignes jsonb,
  p_client text default null, p_telephone text default null, p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_publicite public.publicites%rowtype;
  v_demande app_private.demandes_publicitaires%rowtype;
  v_ligne jsonb;
  v_article record;
  v_quantite integer;
  v_remise numeric;
  v_prix integer;
  v_total bigint := 0;
  v_total_ligne bigint;
  v_client text;
  v_telephone text;
  v_note text;
  v_nom_client text;
  v_remplacees bigint;
  v_assigne uuid;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_cle_soumission is null or jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Demande invalide.';
  end if;
  if jsonb_array_length(p_lignes) not between 1 and 50
    or exists (
      select 1 from jsonb_array_elements(p_lignes) e(ligne)
      where jsonb_typeof(e.ligne) is distinct from 'object'
        or coalesce(e.ligne ->> 'article_id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or coalesce(e.ligne ->> 'photo_id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or case
          when coalesce(e.ligne ->> 'quantite', '') ~ '^[0-9]{1,3}$'
            then (e.ligne ->> 'quantite')::integer not between 1 and 100
          else true
        end
        or (e.ligne ->> 'taille') not in
          ('S', 'M', 'L', 'X', 'XL', '2XL', '3XL', '4XL', '5XL')
    ) or exists (
      select 1 from jsonb_array_elements(p_lignes) e(ligne)
      group by lower(e.ligne ->> 'photo_id') having count(*) > 1
    ) then
    raise exception using errcode = '22023', message = 'Sélection invalide.';
  end if;
  select * into v_lien from app_private.publicites_recus p
  where p.jeton = p_jeton and p.revoque_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;
  if v_lien.commande_id is null then
    v_client := coalesce(nullif(btrim(p_client), ''), 'Client');
    v_telephone := nullif(btrim(p_telephone), '');
    v_note := nullif(btrim(p_note), '');
    if char_length(v_client) > 120 or coalesce(char_length(v_note), 0) > 1000
      or v_telephone is null or char_length(v_telephone) > 30
      or v_telephone !~ '^\+?[0-9 ()-]+$'
      or not app_private.telephone_recu_valide(v_telephone) then
      raise exception using errcode = '22023', message = 'Coordonnées client invalides.';
    end if;
  end if;
  select * into v_demande from app_private.demandes_publicitaires d
  where d.publicite_id = v_lien.publicite_id and d.cle_soumission = p_cle_soumission;
  if found then
    if v_demande.selection is distinct from p_lignes
      or (v_lien.commande_id is null and (
        v_demande.client is distinct from v_client
        or v_demande.telephone is distinct from v_telephone
        or v_demande.note is distinct from v_note
      )) then
      raise exception using errcode = '22023', message = 'Clé de soumission déjà utilisée.';
    end if;
    return jsonb_build_object('reference', v_demande.reference, 'total', v_demande.total);
  end if;
  if exists (
    select 1 from app_private.demandes_publicitaires d
    where d.publicite_id = v_lien.publicite_id and d.cree_le > now() - interval '1 second'
  ) or (
    select count(*) from app_private.demandes_publicitaires d
    where d.publicite_id = v_lien.publicite_id and d.cree_le > now() - interval '1 hour'
  ) >= 120 then
    raise exception using errcode = 'P0001', message = 'Veuillez patienter avant un nouvel envoi.';
  end if;
  select * into v_commande from public.commandes_vente c
  where c.id = v_lien.commande_id for share;
  select * into v_publicite from public.publicites p
  where p.id = v_lien.publicite_id for update;
  if v_publicite.id is null or (v_lien.commande_id is not null and (
    v_commande.id is null
    or nullif(btrim(coalesce(v_commande.client_telephone, '')), '') is null
  )) then
    raise exception using errcode = '55000', message = 'Publicité indisponible.';
  end if;
  if v_lien.commande_id is not null then
    v_client := v_commande.client;
    v_telephone := v_commande.client_telephone;
    v_note := null;
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(v_publicite.groupe_id);

  insert into app_private.demandes_publicitaires(
    publicite_id, cle_soumission, selection, client, telephone, note, total
  ) values (
    v_lien.publicite_id, p_cle_soumission, p_lignes,
    v_client, v_telephone, v_note, 0
  ) returning * into v_demande;

  for v_ligne in
    select e.ligne from jsonb_array_elements(p_lignes) e(ligne)
    order by e.ligne ->> 'article_id', e.ligne ->> 'photo_id'
  loop
    select a.id, a.nom, a.prix_vente, photo.chemin into v_article
    from app_private.publicite_articles_publics ap
    join app_private.publicite_photos_publiques pp on pp.article_public_id = ap.id
    join public.photos_articles photo on photo.id = pp.photo_id and photo.article_id = ap.article_id
    join public.articles a on a.id = ap.article_id
    where ap.publicite_id = v_lien.publicite_id
      and ap.id = (v_ligne ->> 'article_id')::uuid
      and pp.id = (v_ligne ->> 'photo_id')::uuid
      and a.actif is true and a.quantite > 0
    for share of a, photo;
    if not found then
      raise exception using errcode = 'P0002',
        message = 'Un article ou une photo n’est plus disponible. Actualisez la sélection.';
    end if;
    v_quantite := (v_ligne ->> 'quantite')::integer;
    v_remise := app_private.remise_article(v_article.id);
    v_prix := round(v_article.prix_vente::numeric * (100 - v_remise) / 100)::integer;
    v_total_ligne := v_prix::bigint * v_quantite;
    v_total := v_total + v_total_ligne;
    if v_total_ligne > 2147483647 or v_total > 2147483647 then
      raise exception using errcode = '22003', message = 'Montant de la sélection trop élevé.';
    end if;
    insert into app_private.demandes_publicitaires_lignes(
      demande_id, article_id, photo_chemin, nom, quantite,
      prix_initial, remise_pourcentage, prix_unitaire, total, taille
    ) values (
      v_demande.id, v_article.id, v_article.chemin, v_article.nom, v_quantite,
      v_article.prix_vente, v_remise, v_prix, v_total_ligne::integer,
      v_ligne ->> 'taille'
    );
  end loop;
  if exists (
    select 1
    from app_private.demandes_publicitaires_lignes l
    join public.articles a on a.id = l.article_id
    where l.demande_id = v_demande.id
    group by l.article_id, a.quantite
    having sum(l.quantite) > a.quantite
  ) then
    raise exception using errcode = '55000',
      message = 'Une quantité dépasse le stock disponible. Actualisez la sélection.';
  end if;
  update app_private.demandes_publicitaires set total = v_total::integer
  where id = v_demande.id;

  -- Les publicités manuelles remplacent le brouillon du même téléphone.
  -- Les liens de reçu conservent chaque nouvelle demande comme brouillon distinct.
  with remplacees as (
    update app_private.demandes_publicitaires d set statut = 'REMPLACEE'
    where d.publicite_id = v_lien.publicite_id and d.id <> v_demande.id
      and d.statut in ('NOUVELLE', 'EN_COURS')
      and v_lien.commande_id is null
      and regexp_replace(d.telephone, '\D', '', 'g')
        = regexp_replace(v_telephone, '\D', '', 'g')
    returning d.assigne_a, d.cree_le
  )
  select count(*),
    (array_agg(assigne_a order by cree_le desc)
      filter (where assigne_a is not null))[1]
  into v_remplacees, v_assigne
  from remplacees;
  if v_assigne is not null then
    update app_private.demandes_publicitaires set assigne_a = v_assigne
    where id = v_demande.id;
    insert into public.notifications_demandes_publicitaires(
      demande_id, employe_id, groupe_id, type, message
    ) values (
      v_demande.id, v_assigne, v_publicite.groupe_id, 'ASSIGNATION',
      format('Le client a modifié la commande qui vous est assignée : %s.',
        v_demande.reference)
    );
  end if;

  -- Lien de reçu : la publicité du client suit sa dernière commande brouillon.
  if v_lien.commande_id is not null then
    v_nom_client := nullif(btrim(coalesce(v_client, '')), '');
    if lower(v_nom_client) = 'client' then v_nom_client := null; end if;
    if not exists (
      select 1 from app_private.demandes_publicitaires d
      where d.publicite_id = v_lien.publicite_id and d.id <> v_demande.id
    ) then
      update public.publicites
      set nom = 'Publicité ' || coalesce(v_nom_client, 'client'),
          nom_client = v_nom_client, updated_at = now()
      where id = v_lien.publicite_id;
    else
      update public.publicites set updated_at = now()
      where id = v_lien.publicite_id;
    end if;
    delete from public.publicite_articles
    where publicite_id = v_lien.publicite_id;
    insert into public.publicite_articles(
      publicite_id, article_code, position, selection_order, photo_publicite
    )
    select v_lien.publicite_id, s.code, s.rang, s.rang, s.photo
    from (
      select a.code,
        row_number() over (order by a.nom, a.code)::integer as rang,
        (array_agg(l.photo_chemin order by l.photo_chemin))[1] as photo
      from app_private.demandes_publicitaires_lignes l
      join public.articles a on a.id = l.article_id
      where l.demande_id = v_demande.id
      group by a.code, a.nom
    ) s;
  end if;

  insert into public.notifications_demandes_publicitaires(
    demande_id, employe_id, groupe_id, message
  )
  select v_demande.id, e.id, v_publicite.groupe_id,
    format('%s %s : %s article(s), total estimé %s FCFA.',
      case when v_remplacees > 0 then 'Commande client modifiée'
        else 'Nouvelle commande client' end,
      v_demande.reference,
      (select sum(l.quantite) from app_private.demandes_publicitaires_lignes l
       where l.demande_id = v_demande.id), v_total)
  from public.employes e
  where e.actif is true and (
    (e.role = 'ADMINISTRATEUR' and e.id = v_publicite.cree_par)
    or (e.groupe_id = v_publicite.groupe_id and (
      e.role = 'PROPRIETAIRE'
      or e.id = v_commande.cree_par
      or (e.role = 'GESTIONNAIRE' and (
        e.id = v_publicite.assigned_to
        or e.id = v_publicite.cree_par
        or exists (
          select 1 from public.commandes_vente_assignees a
          where a.commande_id = v_commande.id and a.employe_id = e.id
        )
      ))
    ))
  )
  on conflict (demande_id, employe_id, type) do nothing;
  return jsonb_build_object('reference', v_demande.reference, 'total', v_total);
end
$function$;

notify pgrst, 'reload schema';
