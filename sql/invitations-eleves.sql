-- Talk International : un prof invite ses propres élèves. L'élève qui ouvre le lien du prof et crée son compte est rattaché à ce prof.
-- Le site envoie l'invitation par e-mail (fonction « invitation-eleve », à créer avant). La commission ne change pas. À lancer une fois dans Supabase (SQL Editor). N'efface aucune donnée. Peut être relancé sans risque.
begin;

-- Une ligne par élève invité ou rattaché. Lue et modifiée seulement par les fonctions ci-dessous.
create table if not exists public.invitations_eleves (
  id bigint generated always as identity primary key,
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  email text check (email = lower(trim(email)) and email like '%_@_%._%'),
  prenom text,
  student_id uuid references auth.users(id) on delete cascade,
  invite_le timestamptz not null default now(),
  rejoint_le timestamptz,
  unique (teacher_id, email),
  unique (teacher_id, student_id)
);
alter table public.invitations_eleves add column if not exists mail_le timestamptz;                       -- e-mail parti
alter table public.invitations_eleves add column if not exists essais integer not null default 0;
alter table public.invitations_eleves add column if not exists demande_le timestamptz not null default now(); -- dernier envoi demandé
alter table public.invitations_eleves add column if not exists retire_le timestamptz;                      -- retirée par le prof, effacée le lendemain
create index if not exists invitations_eleves_eleve on public.invitations_eleves (student_id);
alter table public.invitations_eleves enable row level security;
revoke all on public.invitations_eleves from public, anon, authenticated;
grant select, update on public.invitations_eleves to service_role;

-- ===== Côté prof =====
create or replace function public.inviter_eleve(p_email text, p_prenom text)
returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); e text := lower(trim(p_email)); n text := left(trim(p_prenom), 60);
begin
  if not exists (select 1 from public.teachers t where t.id = v and t.statut = 'valide') then
    raise exception 'Vous pourrez inviter vos élèves quand votre profil sera en ligne.'; end if;
  if e is null or length(e) > 200 or e not like '%_@_%._%' then raise exception 'Cette adresse e-mail n''est pas correcte.'; end if;
  if coalesce(n, '') = '' or n ~ '[/@<>]|www\.' then raise exception 'Indiquez seulement le prénom.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('inviter' || v::text, 0));
  if (select count(*) from public.invitations_eleves i where i.teacher_id = v and i.student_id is null and i.retire_le is null) >= 200 then
    raise exception 'Vous avez déjà 200 invitations en attente. Retirez-en avant d''en ajouter.'; end if;
  -- contre les envois abusifs : 30 élèves par jour et par prof, un seul e-mail par élève en 24 heures
  if (select count(*) from public.invitations_eleves i where i.teacher_id = v and i.email <> e and i.demande_le > now() - interval '1 day') >= 30 then
    raise exception 'Vous avez déjà invité 30 élèves aujourd''hui. Continuez demain, ou envoyez votre lien.'; end if;
  insert into public.invitations_eleves as x (teacher_id, email, prenom) values (v, e, n)
  on conflict (teacher_id, email) do update set prenom = excluded.prenom, invite_le = now(), retire_le = null,
    mail_le = case when x.demande_le < now() - interval '1 day' then null else x.mail_le end,
    essais = case when x.demande_le < now() - interval '1 day' then 0 else x.essais end,
    demande_le = case when x.demande_le < now() - interval '1 day' then now() else x.demande_le end
  where x.student_id is null;
end $$;

create or replace function public.mes_invitations()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'prenom', coalesce(nullif(trim(p.prenom), ''), i.prenom, 'Élève'),
      'invite_le', i.invite_le, 'rejoint_le', i.rejoint_le, 'mail_le', i.mail_le, 'echec', i.mail_le is null and i.essais >= 5) order by i.rejoint_le is not null, i.invite_le desc), '[]'::jsonb)
  from public.invitations_eleves i left join public.profiles p on p.id = i.student_id
  where i.teacher_id = auth.uid() and i.retire_le is null and (i.student_id is not null or i.invite_le > now() - interval '6 months')
$$;

create or replace function public.annuler_invitation(p_id bigint)
returns void language sql security definer set search_path = '' as $$
  update public.invitations_eleves i set retire_le = now() where i.id = p_id and i.teacher_id = auth.uid() and i.student_id is null
$$;

-- ===== Côté élève =====
create or replace function public.mes_profs()
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(i.teacher_id order by i.rejoint_le desc), '{}') from public.invitations_eleves i where i.student_id = auth.uid()
$$;

-- Appelée seulement après que l'élève a ouvert le lien du prof : un prof ne peut pas savoir si une adresse a déjà un compte.
create or replace function public.rejoindre_prof(p_prof uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); e text;
begin
  if not exists (select 1 from public.profiles p where p.id = v and p.role = 'eleve') then return false; end if;
  if not exists (select 1 from public.teachers t where t.id = p_prof and t.statut = 'valide') then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended('rejoindre' || v::text, 0));
  if exists (select 1 from public.invitations_eleves i where i.teacher_id = p_prof and i.student_id = v) then return true; end if;
  select lower(u.email) into e from auth.users u where u.id = v and u.email_confirmed_at is not null;
  update public.invitations_eleves i set student_id = v, rejoint_le = now(), retire_le = null where i.teacher_id = p_prof and i.email = e and i.student_id is null;
  if not found then insert into public.invitations_eleves (teacher_id, student_id, rejoint_le) values (p_prof, v, now()); end if;
  return true;
end $$;

-- ===== E-mails : lue seulement par la fonction « invitation-eleve » =====
create or replace function public.invitations_a_envoyer()
returns table (id bigint, email text, prenom text, prof_id uuid, prof text, langue text, essais integer)
language sql stable security definer set search_path = '' as $$
  select i.id, i.email, i.prenom, t.id, t.prenom_affiche::text, t.langue::text, i.essais
  from public.invitations_eleves i join public.teachers t on t.id = i.teacher_id and t.statut = 'valide'
  where i.email is not null and i.student_id is null and i.retire_le is null and i.mail_le is null and i.essais < 5
  order by i.id limit 20
$$;
revoke all on function public.invitations_a_envoyer() from public, anon, authenticated;
grant execute on function public.invitations_a_envoyer() to service_role;

do $$ declare f text; begin
  foreach f in array array['inviter_eleve(text,text)', 'mes_invitations()', 'annuler_invitation(bigint)', 'mes_profs()', 'rejoindre_prof(uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- Chaque nuit : une invitation restée sans réponse est effacée après 6 mois
create extension if not exists pg_cron;
select cron.schedule('talk-invitations', '20 3 * * *', $$delete from public.invitations_eleves where student_id is null and (invite_le < now() - interval '6 months' or retire_le < now() - interval '1 day')$$);

commit;

-- Chaque minute, seulement s'il y a une invitation à envoyer. L'appel reprend celui de « talk-signalements », avec ses clés.
do $$ begin
  if not exists (select 1 from cron.job where jobname = 'talk-signalements') then
    raise warning 'La tâche « talk-signalements » est absente : les invitations ne partiront pas par e-mail.'; end if;
end $$;
select cron.schedule('talk-invitations-mail', '* * * * *', regexp_replace(replace(command, '/signalement''', '/invitation-eleve'''), '\s+where exists.*$', '') || ' where exists (select 1 from public.invitations_a_envoyer())') from cron.job where jobname = 'talk-signalements';
