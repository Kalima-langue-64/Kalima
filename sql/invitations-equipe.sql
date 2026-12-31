-- Talk International : l'invitation d'un collaborateur part toute seule par e-mail (fonction « invitation-equipe », à créer avant).
-- À lancer dans Supabase (SQL Editor), après collaborateurs.sql. N'efface aucune donnée. Peut être relancé sans risque.
begin;

-- Les personnes déjà invitées avant cette mise à jour ne reçoivent rien d'elles-mêmes : l'administrateur choisit « Renvoyer l'invitation ».
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'collaborateurs' and column_name = 'mail_le') then
    alter table public.collaborateurs add column mail_le timestamptz;                  -- e-mail parti
    alter table public.collaborateurs add column essais integer not null default 0;
    alter table public.collaborateurs add column auto boolean not null default false;  -- faux : invitée avant l'envoi automatique
  end if;
end $$;
grant select, update on public.collaborateurs to service_role;

create or replace function public.liste_collaborateurs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('email', c.email, 'prenom', c.prenom, 'invite_le', c.invite_le, 'actif_le', c.actif_le,
      'mail_le', c.mail_le, 'attente', c.auto and c.mail_le is null and c.essais < 5, 'echec', c.auto and c.mail_le is null and c.essais >= 5) order by c.invite_le) from public.collaborateurs c), '[]'::jsonb);
end $$;

-- Ajoute la personne, ou lui renvoie son invitation si elle n'est pas encore entrée. Un e-mail au plus toutes les 5 minutes.
create or replace function public.ajouter_collaborateur(p_email text, p_prenom text)
returns void language plpgsql security definer set search_path = '' as $$
declare e text := lower(trim(p_email)); n text := left(trim(p_prenom), 60); r text;
begin
  if not public.est_proprietaire() then raise exception 'Réservé à l''administrateur.'; end if;
  if e is null or length(e) > 200 or e not like '%_@_%._%' then raise exception 'Cette adresse e-mail n''est pas correcte.'; end if;
  if coalesce(n, '') = '' then raise exception 'Indiquez le prénom.'; end if;
  select p.role into r from auth.users u join public.profiles p on p.id = u.id where lower(u.email) = e;
  if r = 'admin' then raise exception 'Cette adresse est déjà celle de l''administrateur.'; end if;
  if r in ('prof', 'ecole') then raise exception 'Cette adresse sert déjà à un compte prof ou école. Demandez une autre adresse.'; end if;
  if exists (select 1 from public.collaborateurs c where c.email = e and c.actif_le is null and c.mail_le > now() - interval '5 minutes') then
    raise exception 'L''invitation vient de partir. Attendez 5 minutes avant de la renvoyer.'; end if;
  insert into public.collaborateurs as x (email, prenom, auto) values (e, n, true)
  on conflict (email) do update set prenom = excluded.prenom,
    auto = x.auto or x.actif_le is null,
    mail_le = case when x.actif_le is null then null else x.mail_le end,
    essais = case when x.actif_le is null then 0 else x.essais end;
end $$;

-- Lue seulement par la fonction « invitation-equipe »
create or replace function public.equipe_a_envoyer()
returns table (email text, prenom text, essais integer)
language sql stable security definer set search_path = '' as $$
  select c.email, c.prenom, c.essais from public.collaborateurs c
  where c.auto and c.actif_le is null and c.mail_le is null and c.essais < 5 order by c.invite_le limit 20
$$;
revoke all on function public.equipe_a_envoyer() from public, anon, authenticated;
grant execute on function public.equipe_a_envoyer() to service_role;

commit;

-- Chaque minute, seulement s'il y a une invitation à envoyer. L'appel reprend celui de « talk-signalements », avec ses clés.
do $$ begin
  if not exists (select 1 from cron.job where jobname = 'talk-signalements') then
    raise exception 'La tâche « talk-signalements » est absente : les invitations ne partiraient pas.'; end if;
end $$;
select cron.schedule('talk-invitations-equipe', '* * * * *', regexp_replace(replace(command, '/signalement''', '/invitation-equipe'''), '\s+where exists.*$', '') || ' where exists (select 1 from public.equipe_a_envoyer())') from cron.job where jobname = 'talk-signalements';
