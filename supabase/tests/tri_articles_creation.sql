-- À exécuter avec la migration dans une transaction annulée.
do $test$
declare
  prefixe text := 'TEST-TRI-' || gen_random_uuid()::text;
  codes text[];
begin
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, created_at)
  values
    (prefixe || '-A', 'Ancien', 1000, 400, 1, '2026-01-01 10:00:00+00'),
    (prefixe || '-C', 'Récent C', 1000, 400, 1, '2026-02-01 10:00:00+00'),
    (prefixe || '-B', 'Récent B', 1000, 400, 1, '2026-02-01 10:00:00+00');

  select array_agg(code) into codes
  from (
    select code from public.get_articles_localisation()
    where code like prefixe || '%'
    order by created_at desc nulls last, code asc
  ) articles;

  if codes is distinct from array[prefixe || '-B', prefixe || '-C', prefixe || '-A']
    or not has_function_privilege('authenticated', 'public.get_articles_localisation()', 'execute')
    or has_function_privilege('anon', 'public.get_articles_localisation()', 'execute') then
    raise exception 'Tri ou accès au catalogue incorrect';
  end if;
end
$test$;
