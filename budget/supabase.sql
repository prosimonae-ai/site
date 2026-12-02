-- ═══════════════════════════════════════════════════════════════════════════
-- Budget : base protégée. À coller UNE fois dans Supabase → SQL Editor → Run.
-- Personne ne peut lire ou écrire les tables directement (sécurité au niveau
-- des lignes activée, aucune règle d'accès) : tout passe par les fonctions
-- ci-dessous, qui vérifient le code secret de l'app ou la clé du raccourci.
-- ═══════════════════════════════════════════════════════════════════════════
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.budget_tx (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  amount numeric(12,2) not null,
  merchant text not null default '',
  card text not null default '',
  category text,
  note text not null default '',
  source text not null default 'applepay',
  deleted boolean not null default false
);
create table if not exists public.budget_state (
  id int primary key default 1 check (id = 1),
  state jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create table if not exists public.budget_secret (
  id int primary key default 1 check (id = 1),
  app_hash text not null,
  shortcut_key text not null
);
alter table public.budget_tx enable row level security;
alter table public.budget_state enable row level security;
alter table public.budget_secret enable row level security;
revoke all on public.budget_tx, public.budget_state, public.budget_secret from anon, authenticated;

-- vérifie le code de l'app (stocké seulement sous forme d'empreinte)
create or replace function public.budget_ok(p_code text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists (select 1 from budget_secret where app_hash = encode(digest('budget:' || coalesce(p_code, ''), 'sha256'), 'hex'))
$$;
revoke execute on function public.budget_ok(text) from public, anon, authenticated;

-- première ouverture : choisit le code et crée la clé du raccourci (une seule fois)
create or replace function public.budget_init(p_code text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare k text;
begin
  if exists (select 1 from budget_secret) then raise exception 'deja_configure'; end if;
  if length(coalesce(p_code, '')) < 4 then raise exception 'code_trop_court'; end if;
  k := encode(gen_random_bytes(18), 'hex');
  insert into budget_secret (app_hash, shortcut_key) values (encode(digest('budget:' || p_code, 'sha256'), 'hex'), k);
  insert into budget_state (id) values (1) on conflict do nothing;
  return k;
end $$;

create or replace function public.budget_is_setup() returns boolean
language sql security definer set search_path = public as $$ select exists (select 1 from budget_secret) $$;

-- tout charger (transactions des 400 derniers jours + réglages)
create or replace function public.budget_load(p_code text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  return json_build_object(
    'tx', coalesce((select json_agg(t order by t.at desc) from (select id, at, amount, merchant, card, category, note, source from budget_tx where not deleted and at > now() - interval '400 days') t), '[]'::json),
    'state', (select state from budget_state where id = 1),
    'key', (select shortcut_key from budget_secret limit 1));
end $$;

create or replace function public.budget_save_state(p_code text, p_state jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  insert into budget_state (id, state, updated_at) values (1, p_state, now())
  on conflict (id) do update set state = excluded.state, updated_at = now();
end $$;

-- modifier / supprimer une dépense depuis l'app
create or replace function public.budget_edit(p_code text, p_id bigint, p_category text, p_note text, p_amount numeric, p_merchant text, p_deleted boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  update budget_tx set category = p_category, note = coalesce(p_note, ''), amount = coalesce(p_amount, amount),
    merchant = coalesce(p_merchant, merchant), deleted = coalesce(p_deleted, false) where id = p_id;
end $$;

-- ajouter une dépense à la main depuis l'app
create or replace function public.budget_add_manual(p_code text, p_amount numeric, p_merchant text, p_category text, p_at timestamptz) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint;
begin
  if not budget_ok(p_code) then raise exception 'code_invalide'; end if;
  insert into budget_tx (amount, merchant, category, source, at) values (abs(p_amount), coalesce(p_merchant, ''), p_category, 'manuel', coalesce(p_at, now())) returning id into i;
  return i;
end $$;

-- appelée par le raccourci iPhone à chaque paiement Apple Pay
-- p_amount arrive comme du texte (« 12,50 € ») : on garde les chiffres
create or replace function public.budget_add(p_key text, p_amount text, p_merchant text, p_card text) returns text
language plpgsql security definer set search_path = public as $$
declare a numeric;
begin
  if not exists (select 1 from budget_secret where shortcut_key = p_key) then raise exception 'cle_invalide'; end if;
  a := nullif(replace(regexp_replace(coalesce(p_amount, ''), '[^0-9,.]', '', 'g'), ',', '.'), '')::numeric;
  if a is null then raise exception 'montant_illisible'; end if;
  insert into budget_tx (amount, merchant, card) values (a, coalesce(p_merchant, ''), coalesce(p_card, ''));
  return 'ok';
end $$;

grant execute on function public.budget_init(text), public.budget_is_setup(), public.budget_load(text), public.budget_save_state(text, jsonb),
  public.budget_edit(text, bigint, text, text, numeric, text, boolean), public.budget_add_manual(text, numeric, text, text, timestamptz),
  public.budget_add(text, text, text, text) to anon;
