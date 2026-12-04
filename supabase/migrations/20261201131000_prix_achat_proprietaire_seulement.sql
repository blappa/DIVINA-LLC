-- Seul le propriétaire peut lire les prix d'achat (FCFA et USD) ; les autres
-- rôles passent par les fonctions RPC, qui masquent ces colonnes.
do $migration$
declare
  v_table text;
  v_colonnes text;
begin
  foreach v_table in array array[
    'articles', 'commandes_fournisseurs_lignes', 'approvisionnements'
  ]
  loop
    execute format(
      'revoke select on table public.%I from authenticated, anon', v_table
    );
    select string_agg(quote_ident(column_name), ', ' order by ordinal_position)
    into v_colonnes
    from information_schema.columns
    where table_schema = 'public'
      and table_name = v_table
      and column_name not in ('prix_achat', 'prix_achat_usd');
    execute format(
      'grant select (%s) on table public.%I to authenticated',
      v_colonnes, v_table
    );
  end loop;
end
$migration$;
