-- Inscription des profs en étapes : titre de la fiche, intitulé du diplôme, badge « Diplôme vérifié »
alter table public.teachers add column if not exists titre text;
alter table public.teachers drop constraint if exists teachers_titre_court;
alter table public.teachers add constraint teachers_titre_court check (titre is null or char_length(titre) <= 80);
grant select (titre) on public.teachers to anon, authenticated;
-- L'intitulé est attaché au document : le prof l'ajoute avec son fichier, il ne peut plus le changer après le contrôle.
alter table public.teacher_documents add column if not exists intitule text;
alter table public.teacher_documents drop constraint if exists documents_intitule_court;
alter table public.teacher_documents add constraint documents_intitule_court check (intitule is null or char_length(intitule) <= 200);
-- Seuls les diplômes marqués « conforme » par l'administrateur sont publics, sans le fichier.
create or replace function public.diplomes_verifies() returns table (teacher_id uuid, intitule text)
language sql stable security definer set search_path = '' as $$
  select d.teacher_id, d.intitule from public.teacher_documents d
  where d.type = 'diplome' and d.statut = 'conforme' and public.prof_visible(d.teacher_id)
  order by d.teacher_id
$$;
revoke all on function public.diplomes_verifies() from public;
grant execute on function public.diplomes_verifies() to anon, authenticated;
notify pgrst, 'reload schema';
