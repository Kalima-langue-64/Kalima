-- Talk International : si un prof quitte le site, l'élève garde ses cours restants avec un autre prof, ou se fait rembourser.
-- À lancer une fois dans Supabase (SQL Editor), après suspensions.sql. N'efface aucune donnée existante.
begin;

alter table public.forfaits add column if not exists prof_parti_le timestamptz;
alter table public.forfaits add column if not exists transfere_de bigint references public.forfaits(id);
alter table public.forfaits add column if not exists a_rembourser numeric not null default 0;
create unique index if not exists forfaits_transfere_de on public.forfaits (transfere_de) where transfere_de is not null;
-- un forfait transféré contient seulement les cours restants : de 1 à 10
do $$ declare c record; begin
  for c in select conname from pg_constraint where conrelid = 'public.forfaits'::regclass and contype = 'c'
    and (pg_get_constraintdef(oid) like '%nb = ANY%' or pg_get_constraintdef(oid) like '%statut = ANY%')
  loop execute format('alter table public.forfaits drop constraint %I', c.conname); end loop;
end $$;
alter table public.forfaits add constraint forfaits_nb_ok check (nb in (5, 10) or (transfere_de is not null and nb between 1 and 10));
alter table public.forfaits add constraint forfaits_statut_ok check (statut in ('attente', 'actif', 'rembourse', 'transfere'));

-- Appelée seulement par la fonction de paiement. Le prix par cours ne peut pas augmenter ; s'il baisse, la différence est à rembourser.
create or replace function public.transferer_forfait(p_id bigint, p_eleve uuid, p_prof uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.forfaits%rowtype; t record; s record; u numeric; n bigint; d numeric; taille integer;
begin
  select * into f from public.forfaits x where x.id = p_id and x.student_id = p_eleve for update;
  if not found then raise exception 'Forfait introuvable.'; end if;
  if not f.paye or f.statut <> 'actif' or f.restants < 1 or f.prof_parti_le is null then raise exception 'Ce forfait ne peut pas être transféré.'; end if;
  select x.id, x.prix_heure into t from public.teachers x where x.id = p_prof and x.id <> f.teacher_id and x.id <> p_eleve and public.prof_visible(x.id);
  if not found then raise exception 'Ce prof n''est pas disponible.'; end if;
  select * into s from public.settings x where x.id = 1;
  -- la remise dépend de la taille du forfait acheté au départ
  with recursive o as (select x.id, x.nb, x.transfere_de from public.forfaits x where x.id = f.id
    union all select y.id, y.nb, y.transfere_de from public.forfaits y join o on y.id = o.transfere_de)
  select o.nb into taille from o where o.transfere_de is null;
  u := round(t.prix_heure * (100 - coalesce(case when taille = 10 then s.remise_10 else s.remise_5 end, 0)) / 100, 2);
  if u > f.prix_unitaire then raise exception 'Ce prof est plus cher que votre forfait.'; end if;
  d := (f.prix_unitaire - u) * f.restants;
  update public.forfaits set statut = 'transfere', restants = 0, rembourse = f.restants * f.prix_unitaire where id = f.id;
  insert into public.forfaits (student_id, teacher_id, nb, restants, prix_unitaire, commission_pct, paye, statut, mails, stripe_payment_intent, expire_le, transfere_de, a_rembourser)
  values (f.student_id, t.id, f.restants, f.restants, u, s.commission_pct, true, 'actif', true, f.stripe_payment_intent, f.expire_le, f.id, d) returning id into n;
  return jsonb_build_object('id', n, 'cours', f.restants, 'difference', d);
end $$;
revoke all on function public.transferer_forfait(bigint, uuid, uuid) from public, anon, authenticated;
grant execute on function public.transferer_forfait(bigint, uuid, uuid) to service_role;
commit;
