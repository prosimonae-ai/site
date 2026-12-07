-- ═══════════════════════════════════════════════════════════════════════════
-- Budget v3 : le raccourci Apple Pay ne perd plus jamais un paiement.
-- Si le montant est illisible, la dépense est quand même enregistrée (à 0 €)
-- avec ce que l'iPhone a envoyé dans la note : tu la corriges dans l'app.
-- Montants acceptés : « 12,50 € », « 12.50 », « 1 234,56 € », « 1.234,56 », « -12,50 ».
-- À coller une fois dans Supabase → SQL Editor → Run.
-- ═══════════════════════════════════════════════════════════════════════════
create or replace function public.budget_add(p_key text, p_amount text, p_merchant text, p_card text) returns text
language plpgsql security definer set search_path = public as $$
declare raw text := coalesce(p_amount, ''); d text; a numeric;
begin
  if not exists (select 1 from budget_secret where shortcut_key = p_key) then raise exception 'cle_invalide'; end if;
  d := regexp_replace(raw, '[^0-9,.]', '', 'g');
  -- « 1.234,56 » ou « 1,234.56 » : le dernier séparateur est la virgule des centimes
  if d ~ '[.,]\d{1,2}$' then
    d := regexp_replace(left(d, length(d) - length(substring(d from '[.,]\d{1,2}$'))), '[.,]', '', 'g') || '.' || substring(d from '\d{1,2}$');
  else
    d := regexp_replace(d, '[.,]', '', 'g');
  end if;
  begin a := nullif(d, '')::numeric; exception when others then a := null; end;
  if a is null then
    insert into budget_tx (amount, merchant, card, note) values (0, coalesce(p_merchant, ''), coalesce(p_card, ''), 'Montant à corriger (reçu : « ' || left(raw, 60) || ' »)');
    return 'ok_montant_a_corriger';
  end if;
  insert into budget_tx (amount, merchant, card) values (a, coalesce(p_merchant, ''), coalesce(p_card, ''));
  return 'ok';
end $$;
grant execute on function public.budget_add(text, text, text, text) to anon;
