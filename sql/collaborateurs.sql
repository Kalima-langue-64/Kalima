-- Talk International : accès collaborateur dans l'administration.
-- Un collaborateur fait tout comme l'administrateur, sauf :
--   voir le chiffre d'affaires (montants des cours, des forfaits et des versements),
--   changer la commission et les remises, ajouter ou retirer un collaborateur.
-- À lancer une fois dans Supabase (SQL Editor). N'efface aucune donnée. Peut être relancé sans risque.
begin;

alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (role in ('eleve', 'prof', 'admin', 'ecole', 'collaborateur'));

-- Invitations : une ligne par personne invitée. Lue et modifiée seulement par les fonctions ci-dessous.
create table if not exists public.collaborateurs (
  email text primary key check (email = lower(trim(email)) and email like '%_@_%._%'),
  prenom text not null,
  user_id uuid unique references auth.users(id) on delete set null,
  invite_le timestamptz not null default now(),
  actif_le timestamptz
);
alter table public.collaborateurs enable row level security;
revoke all on public.collaborateurs from public, anon, authenticated;

-- L'administrateur principal, et lui seul
create or replace function public.est_proprietaire()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin') and public.mfa_ok()
$$;

-- Un collaborateur doit toujours être passé par le code à 6 chiffres
create or replace function public.est_collaborateur()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'collaborateur')
$$;

-- Toutes les règles existantes passent par is_admin() : les collaborateurs y entrent ici, une seule fois
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = 'public' as $$
  select public.est_proprietaire() or (public.est_collaborateur() and coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2')
$$;

revoke all on function public.est_proprietaire() from public;
revoke all on function public.est_collaborateur() from public;
grant execute on function public.est_proprietaire() to anon, authenticated, service_role;
grant execute on function public.est_collaborateur() to anon, authenticated, service_role;

-- ===== Ce qu'un collaborateur ne peut pas lire ni changer =====
do $$ declare t text; begin
  foreach t in array array['lessons', 'forfaits', 'retraits', 'versement_infos'] loop
    execute format('drop policy if exists "collaborateur: pas les montants" on public.%I', t);
    execute format('create policy "collaborateur: pas les montants" on public.%I as restrictive for all to authenticated using (not (select public.est_collaborateur())) with check (not (select public.est_collaborateur()))', t);
  end loop;
end $$;

drop policy if exists "collaborateur: pas les réglages" on public.settings;
create policy "collaborateur: pas les réglages" on public.settings as restrictive for update to authenticated
  using (not (select public.est_collaborateur())) with check (not (select public.est_collaborateur()));

-- Supports de base de la bibliothèque : lisibles aussi par un collaborateur
drop policy if exists biblio_f_base_equipe on storage.objects;
create policy biblio_f_base_equipe on storage.objects for select to authenticated
  using (bucket_id = 'bibliotheque' and split_part(name, '/', 1) = 'base' and (select public.is_admin()));

-- Payoneer : réservé à l'administrateur principal
create or replace function public.admin_verifier_payoneer(p_id uuid, p_ok boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  update public.versement_infos set verifie_le = case when p_ok then now() end where teacher_id = p_id;
  if not found then raise exception 'Aucun compte Payoneer indiqué pour ce compte.'; end if;
end $$;

-- Le rôle d'un compte : seul l'administrateur principal peut le changer (ou rejoindre_equipe et retirer_collaborateur).
-- Un collaborateur ne peut pas modifier le profil d'un membre de l'équipe.
create or replace function public.protect_role()
returns trigger language plpgsql security definer set search_path = 'public' as $$
begin
  if auth.uid() is null or coalesce(current_setting('lissane.equipe', true), '') = 'on' or public.est_proprietaire() then return new; end if;
  if old.role in ('admin', 'collaborateur') and old.id <> auth.uid() then raise exception 'Vous ne pouvez pas modifier ce compte.'; end if;
  new.role := old.role;
  return new;
end $$;

-- ===== Les cours, sans les montants, pour un collaborateur =====
create or replace function public.equipe_cours()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then return null; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('sid', l.student_id, 'tid', l.teacher_id, 'prof', t.prenom_affiche, 'eleve', p.prenom,
      'duree', l.duree_min, 'debut', l.starts_at, 'type', l.type, 'paye', l.paye, 'gratuit', l.prix = 0, 'ecole_id', l.ecole_id) order by l.starts_at desc)
    from public.lessons l left join public.teachers t on t.id = l.teacher_id left join public.profiles p on p.id = l.student_id
    where l.statut <> 'annule'), '[]'::jsonb);
end $$;

-- Les litiges, avec le prix du cours concerné : il en faut un pour rembourser
create or replace function public.equipe_litiges()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then return null; end if;
  return coalesce((select jsonb_agg(to_jsonb(d) || jsonb_build_object('profiles', jsonb_build_object('prenom', p.prenom),
      'teachers', jsonb_build_object('prenom_affiche', t.prenom_affiche), 'lessons', jsonb_build_object('starts_at', l.starts_at, 'prix', l.prix)) order by d.created_at desc)
    from public.disputes d left join public.lessons l on l.id = d.lesson_id left join public.teachers t on t.id = d.teacher_id left join public.profiles p on p.id = d.student_id), '[]'::jsonb);
end $$;

-- ===== Gérer les collaborateurs : administrateur principal seulement =====
create or replace function public.liste_collaborateurs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('email', c.email, 'prenom', c.prenom, 'invite_le', c.invite_le, 'actif_le', c.actif_le) order by c.invite_le) from public.collaborateurs c), '[]'::jsonb);
end $$;

create or replace function public.ajouter_collaborateur(p_email text, p_prenom text)
returns void language plpgsql security definer set search_path = '' as $$
declare e text := lower(trim(p_email)); n text := left(trim(p_prenom), 60); r text;
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  if e is null or e not like '%_@_%._%' then raise exception 'Cette adresse e-mail n''est pas correcte.'; end if;
  if coalesce(n, '') = '' then raise exception 'Indiquez le prénom.'; end if;
  select p.role into r from auth.users u join public.profiles p on p.id = u.id where lower(u.email) = e;
  if r = 'admin' then raise exception 'Cette adresse est déjà celle de l''administrateur.'; end if;
  if r in ('prof', 'ecole') then raise exception 'Cette adresse sert déjà à un compte prof ou école. Demandez une autre adresse.'; end if;
  insert into public.collaborateurs (email, prenom) values (e, n) on conflict (email) do update set prenom = excluded.prenom;
end $$;

-- L'accès est coupé tout de suite, même si la personne est connectée
create or replace function public.retirer_collaborateur(p_email text)
returns void language plpgsql security definer set search_path = '' as $$
declare c record;
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  delete from public.collaborateurs x where x.email = lower(trim(p_email)) returning * into c;
  if not found then raise exception 'Collaborateur introuvable.'; end if;
  if c.user_id is not null then
    perform set_config('lissane.equipe', 'on', true);
    update public.profiles p set role = 'eleve' where p.id = c.user_id and p.role = 'collaborateur';
    perform set_config('lissane.equipe', '', true);
  end if;
end $$;

-- La personne invitée, connectée avec l'adresse invitée et confirmée, reçoit son accès
create or replace function public.rejoindre_equipe()
returns boolean language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); e text; r text;
begin
  if v is null then return false; end if;
  select lower(u.email) into e from auth.users u where u.id = v and u.email_confirmed_at is not null;
  if e is null or not exists (select 1 from public.collaborateurs c where c.email = e and (c.user_id is null or c.user_id = v)) then return false; end if;
  select p.role into r from public.profiles p where p.id = v;
  if r = 'collaborateur' then return true; end if;
  if r <> 'eleve' then return false; end if;
  if exists (select 1 from public.lessons l where l.student_id = v) or exists (select 1 from public.forfaits f where f.student_id = v) then
    raise exception 'Cette adresse sert déjà à un compte élève avec des cours. Demandez à être invité avec une autre adresse.'; end if;
  perform set_config('lissane.equipe', 'on', true);
  update public.profiles p set role = 'collaborateur', prenom = coalesce(nullif(trim(p.prenom), ''), (select c.prenom from public.collaborateurs c where c.email = e)) where p.id = v;
  perform set_config('lissane.equipe', '', true);
  update public.collaborateurs c set user_id = v, actif_le = coalesce(c.actif_le, now()) where c.email = e;
  return true;
end $$;

do $$ declare f text; begin
  foreach f in array array['equipe_cours()', 'equipe_litiges()', 'liste_collaborateurs()', 'ajouter_collaborateur(text,text)', 'retirer_collaborateur(text)', 'rejoindre_equipe()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- ===== Messages et présence : un collaborateur compte comme l'équipe =====
create or replace function public.equipe_contacts()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct p.id from public.messages m join public.profiles p on p.id = m.sender_id and p.role in ('admin', 'collaborateur') where m.recipient_id = auth.uid()
$$;

create or replace function public.protect_message()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return new; end if;
  if tg_op = 'INSERT' then new.created_at := now(); new.read_at := null;
    new.mail := not exists (select 1 from public.profiles p where p.id in (new.sender_id, new.recipient_id) and p.role in ('admin', 'collaborateur')); return new; end if;
  old.read_at := coalesce(old.read_at, case when new.read_at is not null then now() end); return old;
end $$;

create or replace function public.je_suis_la(p_salle bigint default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); r text; s bigint;
begin
  if v is null then return; end if;
  select p.role::text into r from public.profiles p where p.id = v;
  if r is null or r in ('admin', 'collaborateur') then return; end if;
  if p_salle is not null then select l.id into s from public.lessons l where l.id = p_salle and v in (l.student_id, l.teacher_id); end if;
  insert into public.presences (user_id, role, vu_le, salle) values (v, r, now(), s)
  on conflict (user_id) do update set role = excluded.role, vu_le = excluded.vu_le, salle = excluded.salle;
end $$;

commit;
