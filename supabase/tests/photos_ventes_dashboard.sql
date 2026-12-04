do $test$
declare
  v_result jsonb;
  v_image text;
  v_code text;
begin
  select image_produit_url, article_code into v_image, v_code
  from public.ventes where client = 'ancienne_unique';
  if v_image is distinct from 'unique.jpg' or v_code is distinct from '001' then
    raise exception 'La vente historique identifiable doit retrouver sa photo';
  end if;
  if exists (
    select 1 from public.ventes
    where client = 'ancienne_ambigue' and image_produit_url is not null
  ) then
    raise exception 'Une vente historique ambiguë ne doit pas recevoir de photo';
  end if;

  v_result := public.enregistrer_vente('001', 2, 'directe');
  if v_result ->> 'article_code' is distinct from '001'
    or v_result ->> 'image_produit_url' is distinct from 'catalogue.jpg' then
    raise exception 'La vente directe doit conserver le code et la photo';
  end if;
  perform public.confirmer_livraison_commande_vente(
    '00000000-0000-0000-0000-000000000003', 'ESPECES'
  );
  select image_produit_url, article_code into v_image, v_code
  from public.ventes where client = 'commande';
  if v_image is distinct from 'commande.jpg' or v_code is distinct from '001' then
    raise exception 'La livraison doit conserver la photo et le code de sa ligne';
  end if;
  begin
    perform public.confirmer_livraison_commande_vente(
      '00000000-0000-0000-0000-000000000003', 'ESPECES'
    );
    raise exception 'Une commande déjà close ne doit pas être confirmée à nouveau';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$test$;
