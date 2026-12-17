-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_id uuid := gen_random_uuid();
  v_photo text := v_id::text || '/client.jpg';
  v_proposition text := v_id::text || '/proposition.jpg';
begin
  insert into storage.objects(bucket_id, name)
  values ('brouillons-vente', v_photo), ('brouillons-vente', v_proposition);

  perform app_private.verifier_photos_brouillon(v_id, jsonb_build_object(
    'selection_client_confirmee', true,
    'lignes', jsonb_build_array(jsonb_build_object('photo_selection_client', v_photo))
  ));
  perform app_private.verifier_photos_brouillon(v_id, jsonb_build_object(
    'selection_client_confirmee', true,
    'lignes', jsonb_build_array(jsonb_build_object(
      'photo_proposition', v_proposition, 'photo_selection_client', v_photo
    ))
  ));
  begin
    perform app_private.verifier_photos_brouillon(v_id, jsonb_build_object(
      'selection_client_confirmee', true,
      'lignes', jsonb_build_array(jsonb_build_object('photo_proposition', v_proposition))
    ));
    raise exception 'Une sélection sans photo du client a été acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform app_private.verifier_photos_brouillon(v_id, jsonb_build_object(
      'selection_client_confirmee', true,
      'lignes', jsonb_build_array(jsonb_build_object(
        'photo_proposition', v_photo, 'photo_selection_client', v_photo
      ))
    ));
    raise exception 'Une photo utilisée deux fois a été acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform app_private.verifier_photos_brouillon(v_id, jsonb_build_object(
      'selection_client_confirmee', true,
      'lignes', jsonb_build_array(jsonb_build_object(
        'photo_selection_client', gen_random_uuid()::text || '/client.jpg'
      ))
    ));
    raise exception 'Une photo d’un autre catalogue a été acceptée';
  exception when invalid_parameter_value then null;
  end;
end
$test$;
