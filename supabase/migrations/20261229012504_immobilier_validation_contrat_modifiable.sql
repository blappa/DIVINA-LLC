create or replace function public.valider_contrat_immobilier_modifie(
  p_action_id uuid,
  p_modifications jsonb
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_champ text;
  v_valeur jsonb;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
    or jsonb_typeof(p_modifications) is distinct from 'object' then
    raise exception using errcode = '42501',
      message = 'Validation de contrat non autorisée.';
  end if;

  select a.* into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
    and a.type_action in ('CONTRAT_CREER', 'CONTRAT_INITIAL', 'CONTRAT_PROLONGER', 'CONTRAT_MODIFIER')
    and ((v_role = 'PROPRIETAIRE' and a.proprietaire_id = v_employe)
      or (v_role = 'ADMINISTRATEUR' and app_private.immobilier_peut_gerer(a.proprietaire_id)))
    and app_private.immobilier_peut_gerer(a.proprietaire_id)
  for update;
  if not found then
    raise exception using errcode = '42501',
      message = 'Contrat en attente inaccessible ou déjà traité.';
  end if;

  for v_champ, v_valeur in select key, value from jsonb_each(p_modifications) loop
    if v_champ not in (
      'date_debut', 'date_fin', 'premiere_echeance', 'loyer_mensuel',
      'montant_caution', 'frequence', 'montant_verse', 'versement_confirme',
      'date_versement', 'mode_paiement', 'reference_versement', 'index_eau',
      'index_electricite', 'document_path', 'justificatif_path'
    ) or (v_action.type_action = 'CONTRAT_PROLONGER'
      and v_champ in ('date_debut', 'montant_caution')) then
      raise exception using errcode = '22023',
        message = 'Champ du contrat non modifiable.';
    end if;

    if v_champ in ('loyer_mensuel', 'montant_caution', 'montant_verse', 'index_eau', 'index_electricite') then
      if jsonb_typeof(v_valeur) is distinct from 'number'
        or (v_valeur #>> '{}')::numeric < 0
        or (v_champ = 'loyer_mensuel' and (v_valeur #>> '{}')::numeric <= 0) then
        raise exception using errcode = '22023', message = 'Montant ou index invalide.';
      end if;
    elsif v_champ = 'versement_confirme' then
      if jsonb_typeof(v_valeur) is distinct from 'boolean' then
        raise exception using errcode = '22023', message = 'Confirmation du versement invalide.';
      end if;
    elsif v_champ in ('document_path', 'justificatif_path') then
      if jsonb_typeof(v_valeur) is distinct from 'string'
        or split_part(v_valeur #>> '{}', '/', 1) <> v_action.proprietaire_id::text then
        raise exception using errcode = '42501', message = 'Document du contrat invalide.';
      end if;
    elsif jsonb_typeof(v_valeur) is distinct from 'string' then
      raise exception using errcode = '22023', message = 'Valeur du contrat invalide.';
    end if;
  end loop;

  if p_modifications ? 'frequence' and p_modifications->>'frequence' not in
    ('MENSUELLE', 'BIMENSUELLE', 'TRIMESTRIELLE', 'SEMESTRIELLE', 'ANNUELLE', 'TOTALITE') then
    raise exception using errcode = '22023', message = 'Fréquence du contrat invalide.';
  end if;
  if p_modifications ? 'mode_paiement' and p_modifications->>'mode_paiement' not in ('ESPECE', 'MOMO') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide.';
  end if;

  update public.immobilier_actions_gestionnaires
  set donnees = donnees || p_modifications
  where id = p_action_id;

  perform public.traiter_action_immobilier_gestionnaire(p_action_id, true, null, null);
end
$function$;

revoke all on function public.valider_contrat_immobilier_modifie(uuid, jsonb) from public, anon;
grant execute on function public.valider_contrat_immobilier_modifie(uuid, jsonb) to authenticated;
notify pgrst, 'reload schema';
