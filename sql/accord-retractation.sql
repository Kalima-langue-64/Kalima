-- Talk International : preuves d'accord (délai de rétractation) et recherche des élèves pour l'administrateur.
-- À lancer une fois dans Supabase (SQL Editor). N'efface et ne modifie aucune donnée existante.
begin;

create table if not exists public.accords_retractation (
  id bigint generated always as identity primary key,
  student_id uuid not null,
  teacher_id uuid not null,
  ecole_id uuid,
  eleve text not null,
  eleve_email text,
  prof text not null,
  ecole text,
  type text not null check (type in ('cours','forfait')),
  debut timestamptz,
  nb int not null check (nb between 1 and 50),
  texte text not null check (char_length(texte) between 20 and 1000),
  accepte_le timestamptz not null default now()
);
create index if not exists accords_retractation_date on public.accords_retractation (accepte_le desc);
create index if not exists accords_retractation_eleve on public.accords_retractation (student_id);

alter table public.accords_retractation enable row level security;
revoke all on public.accords_retractation from public, anon, authenticated;
grant select on public.accords_retractation to authenticated;

-- Lecture : l'élève voit ses accords, l'administrateur les voit tous. Personne ne peut les modifier depuis le site.
drop policy if exists accords_lecture on public.accords_retractation;
create policy accords_lecture on public.accords_retractation for select to authenticated
using (student_id = (select auth.uid()) or (select public.is_admin()));

-- Écriture : seulement par cette fonction. L'élève, les noms et la date viennent du serveur.
create or replace function public.enregistrer_accord(p_teacher uuid, p_type text, p_debut timestamptz, p_nb int, p_texte text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Connectez-vous pour continuer.'; end if;
  insert into public.accords_retractation (student_id, teacher_id, ecole_id, eleve, eleve_email, prof, ecole, type, debut, nb, texte)
  select auth.uid(), t.id, t.ecole_id,
    coalesce(nullif(trim(concat_ws(' ', p.prenom, p.nom)), ''), 'Élève'), u.email::text,
    coalesce(nullif(trim(concat_ws(' ', t.prenom_affiche, tp.nom)), ''), 'Prof'), e.nom,
    p_type, p_debut, p_nb, p_texte
  from public.teachers t
  left join public.profiles tp on tp.id = t.id
  left join public.ecoles e on e.id = t.ecole_id
  left join public.profiles p on p.id = auth.uid()
  left join auth.users u on u.id = auth.uid()
  where t.id = p_teacher;
  if not found then raise exception 'Prof introuvable.'; end if;
end $$;
revoke all on function public.enregistrer_accord(uuid, text, timestamptz, int, text) from public, anon;
grant execute on function public.enregistrer_accord(uuid, text, timestamptz, int, text) to authenticated;

-- Liste des élèves, pour la recherche. Vide pour toute personne qui n'est pas administrateur.
create or replace function public.admin_eleves()
returns table (id uuid, prenom text, nom text, telephone text, pays text, email text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select p.id, p.prenom::text, p.nom::text, p.telephone::text, p.pays::text, u.email::text, p.created_at
  from public.profiles p left join auth.users u on u.id = p.id
  where p.role::text = 'eleve' and public.is_admin()
  order by p.created_at desc
$$;
revoke all on function public.admin_eleves() from public, anon;
grant execute on function public.admin_eleves() to authenticated;

commit;
