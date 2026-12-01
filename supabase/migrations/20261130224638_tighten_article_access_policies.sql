drop policy if exists "Public access articles" on public.articles;

do $migration$
begin
  if exists (
    select 1
    from pg_constraint
    where conrelid = 'public.articles'::regclass
      and conname = 'articles_code_key'
      and contype = 'u'
  ) then
    drop index if exists public.articles_code_unique_idx;
  end if;
end
$migration$;