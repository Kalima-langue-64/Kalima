-- Talk International : factures automatiques.
--   1. Facture du prof (ou de l'école) à l'élève, faite en son nom par le site, dès que le paiement est confirmé.
--   2. Avoir automatique en cas de remboursement.
--   3. Facture de commission de Talk International au prof, une fois par mois.
-- Une facture n'est faite que si l'émetteur a rempli ses informations et donné son accord (mandat de facturation).
-- Les ventes déjà payées sont facturées dès que ces informations sont enregistrées.
-- À lancer une fois dans Supabase (SQL Editor), après collaborateurs.sql. N'efface aucune donnée. Peut être relancé sans risque.
begin;

create sequence if not exists public.facturation_code start 101;
create table if not exists public.facturation (
  compte_id uuid primary key references public.profiles(id) on delete cascade,
  nom text not null check (length(nom) between 2 and 120),
  adresse text not null check (length(adresse) between 5 and 300),
  numero text,          -- SIRET ou numéro d'entreprise
  tva text not null default 'franchise' check (tva in ('franchise', 'exonere', 'tva20', 'autre')),
  tva_texte text,       -- numéro de TVA, ou mention pour « autre »
  mandat_le timestamptz, -- accord pour que les factures soient faites en son nom
  code integer not null default nextval('public.facturation_code'),
  annee integer not null default 0,
  dernier integer not null default 0,
  maj_le timestamptz not null default now()
);

create table if not exists public.factures (
  id bigserial primary key,
  cle text not null unique,   -- empêche de facturer deux fois la même vente
  numero text not null unique,
  type text not null check (type in ('facture', 'avoir', 'commission')),
  emetteur_id uuid not null,
  client_id uuid,
  origine_id bigint references public.factures(id),
  lesson_id bigint,
  forfait_id bigint,
  designation text not null,
  quantite integer not null default 1,
  total numeric(10,2) not null,    -- TTC ; négatif pour un avoir
  tva_taux numeric(4,2) not null default 0,
  commission numeric(10,2) not null default 0, -- part de Talk International sur cette vente
  emetteur jsonb not null,
  client jsonb not null,
  vente_le timestamptz not null,
  created_at timestamptz not null default now(),
  mail boolean not null default false,
  essais integer not null default 0
);
create index if not exists factures_emetteur on public.factures (emetteur_id, created_at);
create index if not exists factures_client on public.factures (client_id, created_at);

-- Lecture : l'émetteur, le client et l'administrateur principal. Écriture : seulement par les fonctions ci-dessous.
alter table public.facturation enable row level security;
alter table public.factures enable row level security;
revoke all on public.facturation, public.factures from public, anon, authenticated;
grant select (compte_id, nom, adresse, numero, tva, tva_texte, mandat_le) on public.facturation to authenticated;
-- la colonne « commission » n'est pas lisible : l'élève n'a pas à la voir
grant select (id, numero, type, emetteur_id, client_id, origine_id, lesson_id, forfait_id, designation, quantite, total, tva_taux, emetteur, client, vente_le, created_at) on public.factures to authenticated;
grant all on public.facturation, public.factures to service_role;
grant usage on sequence public.facturation_code, public.factures_id_seq to service_role;
drop policy if exists "facturation: la sienne" on public.facturation;
create policy "facturation: la sienne" on public.facturation for select to authenticated using (compte_id = (select auth.uid()) and (select public.mfa_ok()));
drop policy if exists "factures: les siennes" on public.factures;
create policy "factures: les siennes" on public.factures for select to authenticated
  using (((select auth.uid()) in (emetteur_id, client_id) and (select public.mfa_ok())) or (select public.est_proprietaire()));

-- Enregistrer ses informations de facturation
create or replace function public.enregistrer_facturation(p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); r text; pays text; n text := trim(p ->> 'nom'); a text := trim(p ->> 'adresse'); num text := nullif(trim(p ->> 'numero'), ''); t text := coalesce(p ->> 'tva', 'franchise'); tt text := nullif(left(trim(p ->> 'tva_texte'), 160), '');
begin
  if v is null or not public.mfa_ok() then raise exception 'Connectez-vous d''abord.'; end if;
  select x.role, x.pays into r, pays from public.profiles x where x.id = v;
  if r not in ('eleve', 'prof', 'ecole', 'admin') then raise exception 'Ce compte n''a pas de facturation.'; end if;
  if coalesce(length(n), 0) not between 2 and 120 then raise exception 'Indiquez le nom qui doit figurer sur les factures.'; end if;
  if coalesce(length(a), 0) not between 5 and 300 then raise exception 'Indiquez l''adresse complète.'; end if;
  if r = 'eleve' then num := null; t := 'franchise'; tt := null;
  else
    if r = 'ecole' then select e.pays into pays from public.ecoles e where e.id = v; end if;
    if num is null then raise exception 'Indiquez votre numéro d''entreprise.'; end if;
    if r = 'admin' or lower(coalesce(pays, '')) = 'france' then
      num := regexp_replace(num, '\s', '', 'g');
      if num !~ '^\d{14}$' then raise exception 'Le numéro SIRET a 14 chiffres.'; end if;
    end if;
    if length(num) > 60 then raise exception 'Le numéro d''entreprise est trop long.'; end if;
    if t in ('tva20', 'autre') and tt is null then raise exception 'Complétez la ligne sur la TVA.'; end if;
    if r <> 'admin' and not coalesce((p ->> 'accord')::boolean, false) then raise exception 'Cochez la case pour que vos factures soient faites automatiquement.'; end if;
  end if;
  insert into public.facturation (compte_id, nom, adresse, numero, tva, tva_texte, mandat_le) values (v, n, a, num, t, tt, case when r <> 'eleve' then now() end)
  on conflict (compte_id) do update set nom = excluded.nom, adresse = excluded.adresse, numero = excluded.numero, tva = excluded.tva, tva_texte = excluded.tva_texte,
    mandat_le = coalesce(public.facturation.mandat_le, excluded.mandat_le), maj_le = now();
  -- factures déjà reçues sans adresse : elles sont complétées, les autres ne changent plus
  if r = 'eleve' then
    update public.factures f set client = f.client || jsonb_build_object('nom', n, 'adresse', a) where f.client_id = v and f.client ->> 'adresse' is null;
  end if;
end $$;

-- Écrit une facture : numéro à la suite, sans trou, pour chaque émetteur
create or replace function public.ecrire_facture(p_cle text, p_type text, p_emetteur uuid, p_client uuid, p_origine bigint, p_lesson bigint, p_forfait bigint, p_designation text, p_quantite integer, p_total numeric, p_commission numeric, p_vente timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.facturation%rowtype; c public.facturation%rowtype; an integer := extract(year from now() at time zone 'Europe/Paris'); cl jsonb;
begin
  select * into e from public.facturation where compte_id = p_emetteur and mandat_le is not null for update;
  if not found or exists (select 1 from public.factures where cle = p_cle) then return; end if;
  if e.annee <> an then e.annee := an; e.dernier := 0; end if;
  e.dernier := e.dernier + 1;
  select * into c from public.facturation where compte_id = p_client;
  if found then cl := jsonb_strip_nulls(jsonb_build_object('nom', c.nom, 'adresse', c.adresse, 'numero', c.numero, 'tva_texte', case when c.tva = 'tva20' then c.tva_texte end));
  else select jsonb_strip_nulls(jsonb_build_object('nom', coalesce(nullif(trim(concat_ws(' ', x.prenom, x.nom)), ''), 'Client'))) into cl from public.profiles x where x.id = p_client; end if;
  insert into public.factures (cle, numero, type, emetteur_id, client_id, origine_id, lesson_id, forfait_id, designation, quantite, total, tva_taux, commission, emetteur, client, vente_le)
  values (p_cle, 'TI' || e.code || '-' || an || '-' || lpad(e.dernier::text, 4, '0'), p_type, p_emetteur, p_client, p_origine, p_lesson, p_forfait, p_designation, p_quantite, round(p_total, 2),
    case when e.tva = 'tva20' then 20 else 0 end, round(p_commission, 2),
    jsonb_strip_nulls(jsonb_build_object('nom', e.nom, 'adresse', e.adresse, 'numero', e.numero, 'tva', e.tva, 'tva_texte', e.tva_texte)), coalesce(cl, '{"nom":"Client"}'::jsonb), p_vente);
  update public.facturation set annee = e.annee, dernier = e.dernier where compte_id = p_emetteur;
end $$;

-- Tâche automatique : fait toutes les factures, tous les avoirs et les factures de commission dus. Peut être relancée sans risque
create or replace function public.generer_factures()
returns integer language plpgsql security definer set search_path = '' as $$
declare x record; avant bigint; proprio uuid; m0 timestamptz := date_trunc('month', now() at time zone 'Europe/Paris') at time zone 'Europe/Paris';
begin
  if not pg_try_advisory_xact_lock(hashtextextended('factures', 0)) then return 0; end if;
  select count(*) into avant from public.factures;
  -- cours seuls payés
  for x in select l.*, coalesce(l.ecole_id, l.teacher_id) em, t.prenom_affiche prof, t.langue from public.lessons l join public.teachers t on t.id = l.teacher_id
      join public.facturation g on g.compte_id = coalesce(l.ecole_id, l.teacher_id) and g.mandat_le is not null
      where l.paye and l.prix > 0 and l.forfait_id is null and not exists (select 1 from public.factures f where f.cle = 'cours:' || l.id) order by l.created_at, l.id limit 200 loop
    perform public.ecrire_facture('cours:' || x.id, 'facture', x.em, x.student_id, null, x.id, null,
      'Cours de langue en ligne (' || coalesce(lower(x.langue), 'langue') || ') avec ' || x.prof || ', ' || x.duree_min || ' min, le ' || to_char(x.starts_at at time zone 'Europe/Paris', 'DD/MM/YYYY'), 1, x.prix, x.prix * coalesce(x.commission_pct, 15) / 100, x.created_at);
  end loop;
  -- forfaits payés, et forfaits repris par un autre prof
  for x in select h.*, coalesce(h.ecole_id, h.teacher_id) em, t.prenom_affiche prof, t.langue from public.forfaits h join public.teachers t on t.id = h.teacher_id
      join public.facturation g on g.compte_id = coalesce(h.ecole_id, h.teacher_id) and g.mandat_le is not null
      where h.paye and h.nb > 0 and h.prix_unitaire > 0 and not exists (select 1 from public.factures f where f.cle = 'forfait:' || h.id) order by h.created_at, h.id limit 200 loop
    perform public.ecrire_facture('forfait:' || x.id, 'facture', x.em, x.student_id, null, null, x.id,
      case when x.transfere_de is null then 'Forfait de ' else 'Reprise de forfait : ' end || x.nb || ' cours de langue en ligne (' || coalesce(lower(x.langue), 'langue') || ') avec ' || x.prof || ', 50 min', x.nb, x.nb * x.prix_unitaire, x.nb * x.prix_unitaire * coalesce(x.commission_pct, 15) / 100, x.created_at);
  end loop;
  -- avoirs : litige remboursé (cours seul, ou cours pris sur un forfait)
  for x in select d.id did, d.montant_rembourse m, f.* from public.disputes d join public.lessons l on l.id = d.lesson_id
      join public.factures f on f.cle = case when l.forfait_id is null then 'cours:' || l.id else 'forfait:' || l.forfait_id end
      where d.statut = 'rembourse' and d.montant_rembourse > 0 and not exists (select 1 from public.factures z where z.cle = 'avoir-litige:' || d.id) loop
    perform public.ecrire_facture('avoir-litige:' || x.did, 'avoir', x.emetteur_id, x.client_id, x.id, x.lesson_id, x.forfait_id, 'Remboursement sur la facture ' || x.numero, 1, -x.m, -x.m * x.commission / nullif(x.total, 0), now());
  end loop;
  -- avoirs : cours seul annulé, pour ce qui n'a pas déjà été remboursé par un litige
  for x in select f.*, f.total + coalesce((select sum(z.total) from public.factures z where z.origine_id = f.id), 0) reste from public.lessons l join public.factures f on f.cle = 'cours:' || l.id
      where l.statut = 'annule' and l.paye and not exists (select 1 from public.factures z where z.cle = 'avoir-cours:' || l.id) loop
    if x.reste > 0 then perform public.ecrire_facture('avoir-cours:' || x.lesson_id, 'avoir', x.emetteur_id, x.client_id, x.id, x.lesson_id, null, 'Annulation de la facture ' || x.numero, 1, -x.reste, -x.reste * x.commission / x.total, now()); end if;
  end loop;
  -- avoirs : cours restants d'un forfait remboursés, ou repris par un autre prof
  for x in select f.*, h.rembourse m, h.statut st from public.forfaits h join public.factures f on f.cle = 'forfait:' || h.id
      where h.statut in ('rembourse', 'transfere') and h.rembourse > 0 and not exists (select 1 from public.factures z where z.cle = 'avoir-forfait:' || h.id) loop
    perform public.ecrire_facture('avoir-forfait:' || x.forfait_id, 'avoir', x.emetteur_id, x.client_id, x.id, null, x.forfait_id,
      case when x.st = 'transfere' then 'Cours restants repris par un autre prof, facture ' else 'Cours non utilisés, facture ' end || x.numero, 1, -x.m, -x.m * x.commission / x.total, now());
  end loop;
  -- commission de Talk International : une facture par prof ou école et par mois terminé
  select p.id into proprio from public.profiles p join public.facturation g on g.compte_id = p.id and g.mandat_le is not null where p.role = 'admin' order by p.created_at limit 1;
  if proprio is not null then
    for x in select f.emetteur_id em, to_char(f.created_at at time zone 'Europe/Paris', 'YYYY-MM') mois, sum(f.commission) c, max(f.created_at) der from public.factures f
        where f.type <> 'commission' and f.created_at < m0 group by 1, 2 having sum(f.commission) <> 0 order by 2, 1 loop
      perform public.ecrire_facture('commission:' || x.em || ':' || x.mois, 'commission', proprio, x.em, null, null, null,
        case when x.c < 0 then 'Avoir sur commission' else 'Commission' end || ' Talk International, ventes de ' || right(x.mois, 2) || '/' || left(x.mois, 4), 1, x.c, 0, x.der);
    end loop;
  end if;
  return (select count(*) from public.factures) - avant;
end $$;

revoke all on function public.ecrire_facture(text, text, uuid, uuid, bigint, bigint, bigint, text, integer, numeric, numeric, timestamptz) from public, anon, authenticated;
revoke all on function public.generer_factures() from public, anon, authenticated;
grant execute on function public.generer_factures() to service_role;
revoke all on function public.enregistrer_facturation(jsonb) from public, anon;
grant execute on function public.enregistrer_facturation(jsonb) to authenticated;

commit;
