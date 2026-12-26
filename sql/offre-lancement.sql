-- Talk International : offre de lancement. Les 20 premiers profs indépendants mis en ligne paient 10 % de commission pendant 6 mois,
-- puis la commission normale revient automatiquement. À lancer une fois dans Supabase (SQL Editor). Ne modifie aucun cours existant.
begin;

alter table public.settings add column if not exists offre_pct numeric not null default 10;
alter table public.settings add column if not exists offre_mois integer not null default 6;
alter table public.settings add column if not exists offre_places integer not null default 20;

-- Une ligne par prof qui profite de l'offre. Le taux et la date de fin sont fixés à la mise en ligne.
create table if not exists public.offre_profs (
  teacher_id uuid primary key references public.teachers(id) on delete cascade,
  pct numeric not null,
  debut timestamptz not null default now(),
  fin timestamptz not null
);
alter table public.offre_profs enable row level security;
revoke all on public.offre_profs from public, anon, authenticated;
grant select, insert, update, delete on public.offre_profs to service_role;

create or replace function public.donner_offre(p_prof uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s record;
begin
  perform pg_advisory_xact_lock(hashtextextended('offre_lancement', 0));
  select x.offre_pct, x.offre_mois, x.offre_places into s from public.settings x where x.id = 1;
  if (select count(*) from public.offre_profs) >= s.offre_places then return; end if;
  insert into public.offre_profs (teacher_id, pct, fin) values (p_prof, s.offre_pct, now() + make_interval(months => s.offre_mois))
  on conflict (teacher_id) do nothing;
end $$;
revoke all on function public.donner_offre(uuid) from public, anon, authenticated;

create or replace function public.offre_a_la_mise_en_ligne()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.statut = 'valide' and new.ecole_id is null then perform public.donner_offre(new.id); end if;
  return null;
end $$;
revoke all on function public.offre_a_la_mise_en_ligne() from public, anon, authenticated;
drop trigger if exists offre_mise_en_ligne on public.teachers;
create trigger offre_mise_en_ligne after insert or update of statut on public.teachers for each row execute function public.offre_a_la_mise_en_ligne();

-- Les profs indépendants déjà en ligne en profitent aussi, dans l'ordre d'inscription, à partir d'aujourd'hui
do $$ declare t record; begin
  for t in select x.id from public.teachers x where x.statut = 'valide' and x.ecole_id is null order by x.created_at loop perform public.donner_offre(t.id); end loop;
end $$;

-- Le taux de l'offre s'applique aux cours réservés et aux forfaits achetés pendant les 6 mois, sauf pour une école.
-- Un cours pris sur un forfait garde le taux de ce forfait.
create or replace function public.appliquer_offre()
returns trigger language plpgsql security definer set search_path = '' as $$
declare j jsonb := to_jsonb(new); p numeric; q timestamptz := coalesce((to_jsonb(new) ->> 'created_at')::timestamptz, now());
begin
  if j ->> 'ecole_id' is not null then return new; end if;
  if j ->> 'forfait_id' is not null then
    select f.commission_pct into p from public.forfaits f where f.id = (j ->> 'forfait_id')::bigint
      and exists (select 1 from public.offre_profs o where o.teacher_id = f.teacher_id and o.pct = f.commission_pct);
  else
    select o.pct into p from public.offre_profs o join public.teachers t on t.id = o.teacher_id
      where o.teacher_id = new.teacher_id and t.ecole_id is null and q >= o.debut and q < o.fin;
  end if;
  if p is not null and p < coalesce(new.commission_pct, 100) then new.commission_pct := p; end if;
  return new;
end $$;
revoke all on function public.appliquer_offre() from public, anon, authenticated;
-- « zz » : passe après les autres automatismes de la table
drop trigger if exists zz_offre_cours on public.lessons;
create trigger zz_offre_cours before insert or update of commission_pct on public.lessons for each row execute function public.appliquer_offre();
drop trigger if exists zz_offre_forfait on public.forfaits;
create trigger zz_offre_forfait before insert or update of commission_pct on public.forfaits for each row execute function public.appliquer_offre();

-- Lu par le site : l'offre et, pour un prof connecté, sa propre date de fin
create or replace function public.offre_lancement()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('pct', s.offre_pct, 'mois', s.offre_mois, 'places', s.offre_places,
    'restantes', greatest(0, s.offre_places - (select count(*) from public.offre_profs)),
    'mon_pct', o.pct, 'fin', o.fin)
  from public.settings s left join public.offre_profs o on o.teacher_id = auth.uid() where s.id = 1
$$;
revoke all on function public.offre_lancement() from public;
grant execute on function public.offre_lancement() to anon, authenticated;
commit;
