-- Talk International : suivi en direct, versement des profs après 15 jours, annulation jusqu'à 12 heures avant.
-- À lancer une fois dans Supabase (SQL Editor). N'efface aucune donnée.
begin;

update public.settings set annulation_h = 12 where id = 1;

-- Payoneer (anciens comptes) : même délai de 15 jours que Stripe
do $do$
declare f regprocedure; d text;
begin
  foreach f in array array['public.demander_retrait()'::regprocedure, 'public.choisir_versement(text,text,text)'::regprocedure] loop
    d := replace(replace(pg_get_functiondef(f), 'interval ''7 days''', 'interval ''15 days'''), 'disponible 7 jours', 'disponible 15 jours');
    execute d;
  end loop;
end $do$;

-- Présence : une ligne par personne connectée, avec sa dernière activité. Pas d'historique.
create table if not exists public.presences (
  user_id uuid primary key,
  role text not null,
  vu_le timestamptz not null default now(),
  salle bigint
);
alter table public.presences enable row level security;
revoke all on public.presences from public, anon, authenticated;

create or replace function public.je_suis_la(p_salle bigint default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); r text; s bigint;
begin
  if v is null then return; end if;
  select p.role::text into r from public.profiles p where p.id = v;
  if r is null or r = 'admin' then return; end if;
  if p_salle is not null then select l.id into s from public.lessons l where l.id = p_salle and v in (l.student_id, l.teacher_id); end if;
  insert into public.presences (user_id, role, vu_le, salle) values (v, r, now(), s)
  on conflict (user_id) do update set role = excluded.role, vu_le = excluded.vu_le, salle = excluded.salle;
end $$;
revoke all on function public.je_suis_la(bigint) from public, anon;
grant execute on function public.je_suis_la(bigint) to authenticated;

create or replace function public.admin_direct()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then return null; end if;
  return jsonb_build_object(
    'personnes', coalesce((select jsonb_agg(jsonb_build_object('role', q.role, 'nom', q.nom, 'salle', q.salle) order by q.role, q.nom)
      from (select pr.role, pr.salle, coalesce(nullif(trim(coalesce(e.nom, concat_ws(' ', coalesce(t.prenom_affiche, p.prenom), p.nom))), ''), 'Sans nom') nom
        from public.presences pr left join public.profiles p on p.id = pr.user_id left join public.teachers t on t.id = pr.user_id left join public.ecoles e on e.id = pr.user_id
        where pr.vu_le > now() - interval '2 minutes') q), '[]'::jsonb),
    'cours', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'type', l.type, 'debut', l.starts_at, 'duree', l.duree_min,
        'prof', t.prenom_affiche, 'eleve', p.prenom, 'langue', t.langue,
        'prof_la', exists (select 1 from public.presences x where x.user_id = l.teacher_id and x.salle = l.id and x.vu_le > now() - interval '2 minutes'),
        'eleve_la', exists (select 1 from public.presences x where x.user_id = l.student_id and x.salle = l.id and x.vu_le > now() - interval '2 minutes')) order by l.starts_at)
      from public.lessons l left join public.teachers t on t.id = l.teacher_id left join public.profiles p on p.id = l.student_id
      where l.statut = 'reserve' and (l.paye or l.prix = 0) and l.starts_at <= now() and l.starts_at + l.duree_min * interval '1 minute' > now()), '[]'::jsonb));
end $$;
revoke all on function public.admin_direct() from public, anon;
grant execute on function public.admin_direct() to authenticated;

commit;
