-- Talk International : garder la preuve de l'accord de l'élève sur le délai de rétractation.
-- À lancer une fois dans Supabase (SQL Editor). N'efface et ne modifie aucune donnée existante.
begin;

create table if not exists public.accords_retractation (
  id bigint generated always as identity primary key,
  student_id uuid not null,
  teacher_id uuid not null,
  type text not null check (type in ('cours','forfait')),
  debut timestamptz,
  nb int not null check (nb between 1 and 50),
  texte text not null check (char_length(texte) between 20 and 1000),
  accepte_le timestamptz not null default now()
);
create index if not exists accords_retractation_eleve on public.accords_retractation (student_id, accepte_le);

alter table public.accords_retractation enable row level security;
revoke all on public.accords_retractation from public, anon, authenticated;
grant select on public.accords_retractation to authenticated;

-- Lecture : l'élève voit ses accords, l'administrateur les voit tous. Personne ne peut les modifier depuis le site.
drop policy if exists accords_lecture on public.accords_retractation;
create policy accords_lecture on public.accords_retractation for select to authenticated
using (student_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'admin'));

-- Écriture : seulement par cette fonction. L'élève et la date viennent du serveur.
create or replace function public.enregistrer_accord(p_teacher uuid, p_type text, p_debut timestamptz, p_nb int, p_texte text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Connectez-vous pour continuer.'; end if;
  if not exists (select 1 from public.teachers t where t.id = p_teacher) then raise exception 'Prof introuvable.'; end if;
  insert into public.accords_retractation (student_id, teacher_id, type, debut, nb, texte)
  values (auth.uid(), p_teacher, p_type, p_debut, p_nb, p_texte);
end $$;
revoke all on function public.enregistrer_accord(uuid, text, timestamptz, int, text) from public, anon;
grant execute on function public.enregistrer_accord(uuid, text, timestamptz, int, text) to authenticated;

commit;
