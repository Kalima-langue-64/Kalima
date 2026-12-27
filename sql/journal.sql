-- Talk International : journal des actions de l'équipe, et suivi des annulations et des remboursements.
-- Le journal se remplit tout seul. L'administrateur principal est le seul à le lire, et personne ne peut le modifier depuis le site.
-- À lancer une fois dans Supabase (SQL Editor), après collaborateurs.sql. N'efface aucune donnée. Peut être relancé sans risque.
begin;

create table if not exists public.journal (
  id bigint generated always as identity primary key,
  qui uuid,
  nom text not null,
  role text not null,
  action text not null,
  cible text,
  detail text,
  le timestamptz not null default now()
);
create index if not exists journal_le on public.journal (le desc);
alter table public.journal enable row level security;
revoke all on public.journal from public, anon, authenticated;
grant select on public.journal to authenticated;
grant select on public.journal to service_role;
drop policy if exists "journal: administrateur" on public.journal;
create policy "journal: administrateur" on public.journal for select to authenticated using ((select public.est_proprietaire()));

-- Note une action. Ne fait rien si la personne n'est pas de l'équipe
create or replace function public.noter(p_qui uuid, p_action text, p_cible text, p_detail text)
returns void language sql security definer set search_path = '' as $$
  insert into public.journal (qui, nom, role, action, cible, detail)
  select p.id, coalesce(nullif(trim(p.prenom), ''), 'Équipe'), p.role, p_action, left(p_cible, 120), nullif(left(p_detail, 400), '') from public.profiles p where p.id = p_qui and p.role in ('admin', 'collaborateur')
$$;
revoke all on function public.noter(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.noter(uuid, text, text, text) to service_role;

create or replace function public.journal_auto()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end; o jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end; x jsonb := coalesce(n, o); s text := n ->> 'statut'; a text; c text; d text;
  prof text; eleve text;
begin
  if v is null or not exists (select 1 from public.profiles p where p.id = v and p.role in ('admin', 'collaborateur')) then return null; end if;
  if x ? 'teacher_id' then select t.prenom_affiche into prof from public.teachers t where t.id = (x ->> 'teacher_id')::uuid; end if;
  if x ? 'student_id' then select p.prenom into eleve from public.profiles p where p.id = (x ->> 'student_id')::uuid; end if;

  if tg_table_name in ('teachers', 'ecoles') then
    c := case tg_table_name when 'teachers' then 'Prof : ' || (x ->> 'prenom_affiche') else 'École : ' || (x ->> 'nom') end;
    if tg_op = 'DELETE' then a := 'Compte supprimé';
    elsif s is distinct from o ->> 'statut' then
      a := case s when 'valide' then case when o ->> 'statut' in ('suspendu', 'exclu') then 'Remis en ligne' else 'Validé' end when 'refuse' then 'Refusé' when 'suspendu' then 'Suspendu' when 'exclu' then 'Exclu' when 'en_attente' then 'Remis en attente' else s end;
      d := case when s in ('refuse', 'suspendu', 'exclu') then n ->> 'motif_refus' end;
    elsif n ->> 'masque' is distinct from o ->> 'masque' then a := case when (n ->> 'masque')::boolean then 'Profil masqué' else 'Profil affiché' end;
    elsif n ->> 'certif_ok' is distinct from o ->> 'certif_ok' then a := case when (n ->> 'certif_ok')::boolean then 'Certification vérifiée' else 'Certification retirée' end; d := n ->> 'certification';
    elsif n ->> 'ecole_id' is distinct from o ->> 'ecole_id' then a := 'École du prof modifiée';
    end if;
  elsif tg_table_name = 'teacher_documents' then
    if tg_op = 'UPDATE' and s is distinct from o ->> 'statut' then
      a := case s when 'conforme' then 'Document accepté' when 'non_conforme' then 'Document refusé' else 'Document à revoir' end; c := 'Prof : ' || prof;
      d := case n ->> 'type' when 'kbis_rne' then 'Preuve d''activité' when 'identite' then 'Pièce d''identité' when 'rib' then 'RIB' when 'diplome' then 'Diplôme' else n ->> 'type' end;
    end if;
  elsif tg_table_name = 'signalements' then
    if s is distinct from o ->> 'statut' then a := case s when 'traite' then 'Signalement traité' when 'sans_suite' then 'Signalement classé sans suite' else 'Signalement rouvert' end;
    elsif n ->> 'note' is distinct from o ->> 'note' then a := 'Note ajoutée à un signalement'; end if;
    c := 'Sur ' || (n ->> 'cible') || ', par ' || (n ->> 'auteur'); d := concat_ws('. ', n ->> 'motif', nullif(n ->> 'note', ''));
  elsif tg_table_name = 'disputes' then
    if s is distinct from o ->> 'statut' then a := case s when 'refuse' then 'Remboursement refusé' when 'rembourse' then 'Litige remboursé' else 'Litige rouvert' end; end if;
    c := concat_ws(' et ', 'Élève : ' || eleve, 'prof : ' || prof); d := n ->> 'motif_refus';
  elsif tg_table_name = 'reviews' then
    if n ->> 'masque' is distinct from o ->> 'masque' then a := case when (n ->> 'masque')::boolean then 'Avis masqué' else 'Avis affiché' end; end if;
    c := 'Prof : ' || prof; d := n ->> 'commentaire';
  elsif tg_table_name = 'eleves_bloques' then
    -- l'élève vient d'être supprimé : ce n'est pas un déblocage
    if tg_op = 'DELETE' and eleve is null then return null; end if;
    a := case tg_op when 'DELETE' then 'Élève débloqué' when 'INSERT' then 'Élève bloqué' end; c := 'Élève : ' || eleve; d := n ->> 'motif';
  elsif tg_table_name = 'profiles' then
    if o ->> 'role' = 'eleve' then a := 'Compte supprimé'; c := 'Élève : ' || (o ->> 'prenom'); end if;
  elsif tg_table_name = 'settings' then
    a := 'Réglages modifiés';
    select string_agg(case k.key when 'commission_pct' then 'commission profs' when 'commission_ecole_pct' then 'commission écoles' when 'remise_5' then 'remise 5 cours' when 'remise_10' then 'remise 10 cours' when 'annulation_h' then 'délai d''annulation' else k.key end || ' : ' || coalesce(o ->> k.key, 'vide') || ' → ' || coalesce(k.value, 'vide'), ', ')
      into d from jsonb_each_text(n) k where k.value is distinct from o ->> k.key and k.key <> 'antirobot_cle';
    if d is null then return null; end if;
  elsif tg_table_name = 'collaborateurs' then
    if tg_op = 'UPDATE' then return null; end if;
    a := case tg_op when 'INSERT' then 'Collaborateur invité' else 'Collaborateur retiré' end; c := x ->> 'prenom'; d := x ->> 'email';
  elsif tg_table_name = 'versement_infos' then
    if tg_op = 'UPDATE' and n ->> 'verifie_le' is distinct from o ->> 'verifie_le' then a := case when n ->> 'verifie_le' is null then 'Compte Payoneer à revérifier' else 'Compte Payoneer vérifié' end; c := 'Prof : ' || prof; end if;
  end if;
  if a is not null then perform public.noter(v, a, c, d); end if;
  return null;
exception when others then
  -- le journal ne doit jamais empêcher une action
  raise warning 'journal : %', sqlerrm; return null;
end $$;
revoke all on function public.journal_auto() from public, anon, authenticated;

do $$ declare t record; begin
  for t in select * from (values ('teachers', 'update or delete'), ('ecoles', 'update or delete'), ('teacher_documents', 'update'), ('signalements', 'update'), ('disputes', 'update'), ('reviews', 'update'),
      ('eleves_bloques', 'insert or delete'), ('profiles', 'delete'), ('settings', 'update'), ('collaborateurs', 'insert or delete'), ('versement_infos', 'update')) x(tb, ev) loop
    execute format('drop trigger if exists zz_journal on public.%I', t.tb);
    execute format('create trigger zz_journal after %s on public.%I for each row execute function public.journal_auto()', t.ev, t.tb);
  end loop;
end $$;

-- ===== Cours annulés et remboursements =====
-- Un collaborateur voit la liste sans les montants.
create or replace function public.equipe_annulations()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare p boolean := public.est_proprietaire();
begin
  if not public.is_admin() then return null; end if;
  return coalesce((select jsonb_agg(to_jsonb(z) || case when p then '{}'::jsonb else '{"montant":null}'::jsonb end order by z.le desc) from (
    select * from (
      select 'cours' genre, coalesce(l.annule_le, l.created_at) le, e.prenom eleve, t.prenom_affiche prof, l.starts_at cours_le, l.annule_par par,
        case when l.prix = 0 then 'gratuit' when l.forfait_id is not null then 'forfait' else 'rembourse' end suite,
        case when l.prix > 0 and l.forfait_id is null then l.prix - coalesce((select sum(d.montant_rembourse) from public.disputes d where d.lesson_id = l.id and d.statut = 'rembourse'), 0) else 0 end montant, null::text motif
      from public.lessons l left join public.profiles e on e.id = l.student_id left join public.teachers t on t.id = l.teacher_id
      where l.statut = 'annule' and (l.paye or l.prix = 0)
        and not exists (select 1 from public.disputes d where d.lesson_id = l.id and d.statut = 'rembourse' and d.montant_rembourse >= l.prix and l.prix > 0)
      union all
      select 'litige', d.created_at, e.prenom, t.prenom_affiche, l.starts_at, null, 'rembourse', d.montant_rembourse, d.motif
      from public.disputes d left join public.lessons l on l.id = d.lesson_id left join public.profiles e on e.id = d.student_id left join public.teachers t on t.id = d.teacher_id
      where d.statut = 'rembourse' and d.montant_rembourse > 0
      union all
      select 'forfait', f.created_at, e.prenom, t.prenom_affiche, null, null, 'rembourse', f.rembourse, 'Cours restants d''un forfait de ' || f.nb
      from public.forfaits f left join public.profiles e on e.id = f.student_id left join public.teachers t on t.id = f.teacher_id
      where f.statut = 'rembourse' and f.rembourse > 0
    ) y order by y.le desc limit 500) z), '[]'::jsonb);
end $$;
revoke all on function public.equipe_annulations() from public, anon;
grant execute on function public.equipe_annulations() to authenticated;

commit;
