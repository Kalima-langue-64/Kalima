-- Talk International : prévient l'administrateur par e-mail à chaque inscription (fonction « avis-inscription », à créer avant).
-- À lancer dans Supabase (SQL Editor). N'efface aucune donnée. Peut être relancé sans risque.
-- Une inscription compte quand la personne a confirmé son adresse e-mail. Un dossier de prof à valider est annoncé à part.
begin;
create table if not exists public.avis_inscription (cle text primary key, mail_le timestamptz, essais integer not null default 0);
alter table public.avis_inscription enable row level security;
revoke all on public.avis_inscription from anon, authenticated;
grant select, insert, update on public.avis_inscription to service_role;

create or replace function public.inscriptions_a_voir()
returns table (cle text, genre text, nom text, email text, detail text, quand timestamptz)
language sql stable security definer set search_path = '' as $$
  select x.* from (
    select 'compte:' || p.id, p.role::text, coalesce(nullif(trim(coalesce(p.prenom, '') || ' ' || coalesce(p.nom, '')), ''), 'Sans nom'), u.email::text, coalesce(p.pays, ''), u.email_confirmed_at
      from public.profiles p join auth.users u on u.id = p.id where p.role::text in ('eleve', 'prof', 'ecole') and u.email_confirmed_at is not null
        and not exists (select 1 from public.collaborateurs c where c.email = lower(u.email))
    union all
    select 'dossier:' || t.id, 'dossier', t.prenom_affiche, u.email::text, t.langue || ' · ' || replace(t.prix_heure::text, '.', ',') || ' € le cours', t.created_at
      from public.teachers t join auth.users u on u.id = t.id where t.statut::text = 'en_attente'
  ) x(cle, genre, nom, email, detail, quand)
  where not exists (select 1 from public.avis_inscription a where a.cle = x.cle and (a.mail_le is not null or a.essais >= 5))
$$;
revoke all on function public.inscriptions_a_voir() from public, anon, authenticated;

-- Donne les inscriptions à annoncer et les réserve
create or replace function public.inscriptions_a_annoncer()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare l jsonb;
begin
  with v as (select * from public.inscriptions_a_voir() order by quand limit 30),
  r as (insert into public.avis_inscription as a (cle, mail_le, essais) select v.cle, now(), 1 from v
        on conflict (cle) do update set mail_le = now(), essais = a.essais + 1 where a.mail_le is null returning a.cle)
  select jsonb_agg(to_jsonb(v) order by v.quand) into l from v join r on r.cle = v.cle;
  return jsonb_build_object('lignes', coalesce(l, '[]'::jsonb),
    'admins', (select coalesce(jsonb_agg(u.email), '[]'::jsonb) from public.profiles p join auth.users u on u.id = p.id where p.role::text = 'admin'));
end $$;
revoke all on function public.inscriptions_a_annoncer() from public, anon, authenticated;
grant execute on function public.inscriptions_a_annoncer() to service_role;

-- Les inscriptions d'avant l'installation ne sont pas annoncées
do $$ begin
  if not exists (select 1 from public.avis_inscription) then
    insert into public.avis_inscription (cle, mail_le) values ('installation', now());
    insert into public.avis_inscription (cle, mail_le) select v.cle, now() from public.inscriptions_a_voir() v;
  end if;
end $$;
commit;

-- Chaque minute, seulement s'il y a quelqu'un à annoncer. L'appel reprend celui de « talk-signalements », avec ses clés.
select cron.schedule('talk-avis-inscription', '* * * * *', regexp_replace(replace(command, '/signalement''', '/avis-inscription'''), '\s+where exists.*$', '') || ' where exists (select 1 from public.inscriptions_a_voir())') from cron.job where jobname = 'talk-signalements';
