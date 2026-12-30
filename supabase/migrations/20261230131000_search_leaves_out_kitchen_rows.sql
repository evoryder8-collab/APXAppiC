-- The search reads every food for every word typed. The 900 cookbook rows would make it slower and would show many foods
-- twice. They exist so that a planned meal can be logged; the plan finds them in the app itself, without a connection.
-- The function is the one of 20261108181100 with one condition more.

create or replace function public.search_food_catalog(
  p_query text,
  p_limit integer default 25
)
returns setof public.foods
language sql
stable
security definer
set search_path = public
as $function$
  with input as (
    select
      public.food_search_normalize(p_query) as needle,
      least(greatest(coalesce(p_limit, 25), 1), 50) as result_limit
  ), candidates as (
    select
      f.id,
      case
        when input.needle in ('oil', 'ulei', 'ol', 'huile', 'olio', 'aceite')
          and coalesce(f.fat_100, 0) >= 90
          and coalesce(f.protein_100, 0) <= 1
          and coalesce(f.carbs_100, 0) <= 1
          and (haystack.value ~ '(extra virgin olive|olive extra virgin|evoo)')
          then -3
        when input.needle in ('oil', 'ulei', 'ol', 'huile', 'olio', 'aceite')
          and coalesce(f.fat_100, 0) >= 90
          and coalesce(f.protein_100, 0) <= 1
          and coalesce(f.carbs_100, 0) <= 1
          and (haystack.value ~ '(olive oil|oil olive|vegetable oil|oil vegetable)')
          then -2
        when input.needle in ('oil', 'ulei', 'ol', 'huile', 'olio', 'aceite')
          and coalesce(f.fat_100, 0) >= 90
          and coalesce(f.protein_100, 0) <= 1
          and coalesce(f.carbs_100, 0) <= 1
          and (' ' || haystack.value || ' ') ~ (' (oil|ulei|ol|huile|olio|aceite) ')
          then -1
        when input.needle in ('oil', 'ulei', 'ol', 'huile', 'olio', 'aceite')
          and haystack.value ~ '(margarine|margarin|margarina)'
          then 1
        else 0
      end as category_rank,
      case
        when public.food_search_normalize(f.name) = input.needle then 0
        when public.food_search_normalize(coalesce(fp.personal_name, '')) = input.needle then 0
        when exists (select from unnest(f.search_aliases) alias where public.food_search_normalize(alias) = input.needle) then 0
        when public.food_search_normalize(f.name) like input.needle || '%' then 1
        when haystack.value like '%' || input.needle || '%' then 2
        else 3
      end as search_rank,
      greatest(
        similarity(haystack.value, input.needle),
        similarity(public.food_search_normalize(f.name), input.needle),
        similarity(public.food_search_normalize(concat_ws(' ', f.brand, f.name)), input.needle)
      ) as fuzzy_rank,
      input.result_limit
    from public.foods f
    cross join input
    left join public.food_preferences fp
      on fp.food_id = f.id
     and fp.user_id = auth.uid()
    cross join lateral (
      select public.food_search_normalize(concat_ws(
        ' ', f.name, f.brand, f.names_i18n::text, array_to_string(f.search_aliases, ' '),
        fp.personal_name, array_to_string(fp.aliases, ' ')
      )) as value
    ) haystack
    where auth.uid() is not null
      and coalesce(f.provider_product_id, '') not like 'fitr-kitchen:%'
      and (f.owner_user_id is null or f.owner_user_id = auth.uid())
      and coalesce(fp.hidden, false) = false
      and length(input.needle) >= 2
      and public.food_search_every_query_token_matches(input.needle, haystack.value)
  )
  select f.*
  from candidates
  join public.foods f on f.id = candidates.id
  order by candidates.category_rank, candidates.search_rank, candidates.fuzzy_rank desc, f.name, candidates.id
  limit (select result_limit from input);
$function$;
