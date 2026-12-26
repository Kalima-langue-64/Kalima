-- Talk International : rappel par e-mail aux profs et aux écoles dont le dossier n'est pas complet 3 jours après l'inscription.
-- À lancer une fois dans Supabase (SQL Editor), après avoir créé la fonction « rappel-dossier ». N'efface aucune donnée.
create extension if not exists pg_cron;
create extension if not exists pg_net;
begin;

-- Un seul rappel par personne
create table if not exists public.rappels_dossier (
  user_id uuid primary key references auth.users(id) on delete cascade,
  mail_le timestamptz,
  essais integer not null default 0
);
alter table public.rappels_dossier enable row level security;
revoke all on public.rappels_dossier from public, anon, authenticated;
grant select, insert, update, delete on public.rappels_dossier to service_role;

-- Inscrits depuis 3 à 30 jours, adresse confirmée, en attente, avec ce qui manque
create or replace function public.dossiers_incomplets()
returns table (user_id uuid, email text, prenom text, role text, manque text[])
language sql stable security definer set search_path = '' as $$
  select x.id, x.email, x.prenom, x.role, x.manque from (
    select u.id, u.email::text, p.prenom::text, p.role::text,
      case when p.role::text = 'prof' then
        case when t.id is null then array['Votre profil de prof']
          when t.statut::text <> 'en_attente' then '{}'::text[]
          else array_remove(array[
            case when t.ecole_id is null and not exists (select 1 from public.teacher_documents d where d.teacher_id = t.id and d.type::text = 'kbis_rne') then 'Preuve d''activité (Kbis, RNE ou équivalent)' end,
            case when not exists (select 1 from public.teacher_documents d where d.teacher_id = t.id and d.type::text = 'identite') then 'Pièce d''identité' end,
            case when t.video_path is null then 'Vidéo de présentation' end], null) end
      else
        case when e.id is null then array['Le dossier de votre école']
          when e.statut::text <> 'en_attente' then '{}'::text[]
          else array_remove(array[
            case when not exists (select 1 from public.ecole_documents d where d.ecole_id = e.id and d.type::text = 'registre') then 'Preuve d''existence de l''école' end,
            case when not exists (select 1 from public.ecole_documents d where d.ecole_id = e.id and d.type::text = 'identite') then 'Pièce d''identité du responsable' end], null) end
      end as manque
    from auth.users u join public.profiles p on p.id = u.id
    left join public.teachers t on t.id = u.id left join public.ecoles e on e.id = u.id
    left join public.rappels_dossier r on r.user_id = u.id
    where p.role::text in ('prof', 'ecole') and u.email_confirmed_at is not null
      and u.created_at < now() - interval '3 days' and u.created_at > now() - interval '30 days'
      and r.mail_le is null and coalesce(r.essais, 0) < 5) x
  where cardinality(x.manque) > 0 order by x.id limit 50
$$;
revoke all on function public.dossiers_incomplets() from public, anon, authenticated;
grant execute on function public.dossiers_incomplets() to service_role;
commit;

-- Tous les jours à 9 h (heure universelle). L'appel reprend celui de « talk-signalements », avec ses clés.
select cron.schedule('talk-rappel-dossier', '0 9 * * *', regexp_replace(replace(command, '/signalement''', '/rappel-dossier'''), '\s+where exists.*$', '')) from cron.job where jobname = 'talk-signalements';
