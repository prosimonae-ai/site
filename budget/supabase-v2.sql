-- ═══════════════════════════════════════════════════════════════════════════
-- Budget v2 : enregistrer UN réglage à la fois (un budget, un abonnement,
-- une catégorie…) au lieu de tout le bloc. Deux appareils ne s'écrasent plus.
-- À coller une fois dans Supabase → SQL Editor → Run (après supabase.sql).
-- ═══════════════════════════════════════════════════════════════════════════

-- p_path : ex. {budgets,courses} ou {subs,s1abc} ; p_value null = supprimer la clé
create or replace function public.budget_patch(p_code text, p_path text[], p_value jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare st jsonb;
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  if p_path is null or array_length(p_path, 1) is null or array_length(p_path, 1) > 3 then raise exception 'chemin_invalide'; end if;
  insert into budget_state (id) values (1) on conflict do nothing;
  select state into st from budget_state where id = 1 for update;
  if p_value is null or p_value = 'null'::jsonb then
    st := st #- p_path;
  else
    -- crée les niveaux intermédiaires s'ils n'existent pas encore
    for i in 1 .. array_length(p_path, 1) - 1 loop
      if st #> p_path[1:i] is null or jsonb_typeof(st #> p_path[1:i]) <> 'object' then st := jsonb_set(st, p_path[1:i], '{}'::jsonb, true); end if;
    end loop;
    st := jsonb_set(st, p_path, p_value, true);
  end if;
  update budget_state set state = st, updated_at = now() where id = 1;
end $$;

-- relire seulement les réglages (pour se remettre à jour sans tout recharger)
create or replace function public.budget_state_get(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  return (select state from budget_state where id = 1);
end $$;

grant execute on function public.budget_patch(text, text[], jsonb), public.budget_state_get(text) to anon;
