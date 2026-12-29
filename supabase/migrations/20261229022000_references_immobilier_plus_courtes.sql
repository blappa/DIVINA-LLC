create or replace function app_private.generer_reference_facture_immobiliere()
returns trigger
language plpgsql security invoker set search_path = ''
as $function$
declare
  v_precedente uuid;
begin
  new.id := coalesce(new.id, gen_random_uuid());
  if nullif(btrim(new.reference), '') is null then
    new.reference := 'F-'
      || to_char(coalesce(new.date_limite, current_date), 'YYMMDD')
      || '-' || upper(left(replace(new.id::text, '-', ''), 8));
  end if;
  if new.facture_precedente_id is null then
    select f.id into v_precedente
    from public.immobilier_v_factures f
    where f.proprietaire_id = new.proprietaire_id
      and f.locataire_id = new.locataire_id
      and f.archive is false
      and f.montant_restant > 0
    order by f.date_limite, f.created_at
    limit 1;
    new.facture_precedente_id := v_precedente;
  end if;
  return new;
end
$function$;

notify pgrst, 'reload schema';
