-- Talk International : signalements entre élèves et profs, et blocage d'un élève par l'administrateur.
-- À lancer une fois dans Supabase (SQL Editor). N'efface et ne modifie aucune donnée existante.
begin;

create table if not exists public.signalements (
  id bigint generated always as identity primary key,
  auteur_id uuid not null,
  cible_id uuid not null,
  sens text not null check (sens in ('eleve_prof','prof_eleve')),
  auteur text not null, auteur_email text,
  cible text not null, cible_email text,
  motif text not null check (char_length(motif) between 3 and 80),
  texte text not null check (char_length(texte) between 10 and 3000),
  statut text not null default 'ouvert' check (statut in ('ouvert','traite','sans_suite')),
  note text check (char_length(note) <= 2000),
  created_at timestamptz not null default now(),
  traite_le timestamptz,
  mail_le timestamptz,
  essais int not null default 0
);
create index if not exists signalements_cible on public.signalements (cible_id);
create index if not exists signalements_mail on public.signalements (id) where mail_le is null;
alter table public.signalements enable row level security;
revoke all on public.signalements from public, anon, authenticated;
grant select on public.signalements to authenticated;
grant update (statut, note, traite_le) on public.signalements to authenticated;
drop policy if exists signalements_admin_lire on public.signalements;
create policy signalements_admin_lire on public.signalements for select to authenticated using ((select public.is_admin()));
drop policy if exists signalements_admin_traiter on public.signalements;
create policy signalements_admin_traiter on public.signalements for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));

create table if not exists public.eleves_bloques (
  student_id uuid primary key,
  motif text not null check (char_length(motif) between 3 and 300),
  depuis timestamptz not null default now()
);
alter table public.eleves_bloques enable row level security;
revoke all on public.eleves_bloques from public, anon, authenticated;
grant select, insert, delete on public.eleves_bloques to authenticated;
drop policy if exists eleves_bloques_admin on public.eleves_bloques;
create policy eleves_bloques_admin on public.eleves_bloques for all to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));

-- Signaler : l'auteur, les noms et la date viennent du serveur. La personne signalée n'est pas prévenue.
create or replace function public.signaler(p_cible uuid, p_motif text, p_texte text)
returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := auth.uid(); r text; c text;
begin
  if v is null then raise exception 'Connectez-vous pour signaler quelqu''un.'; end if;
  if v = p_cible then raise exception 'Vous ne pouvez pas vous signaler vous-même.'; end if;
  select p.role::text into r from public.profiles p where p.id = v;
  select p.role::text into c from public.profiles p where p.id = p_cible;
  if r = 'eleve' then
    if not exists (select 1 from public.teachers t where t.id = p_cible) then raise exception 'Prof introuvable.'; end if;
  elsif r = 'prof' and c = 'eleve' then
    if not exists (select 1 from public.lessons l where l.teacher_id = v and l.student_id = p_cible)
       and not exists (select 1 from public.messages m where (m.sender_id = v and m.recipient_id = p_cible) or (m.sender_id = p_cible and m.recipient_id = v))
    then raise exception 'Vous pouvez signaler seulement un élève avec qui vous avez eu un cours ou une conversation.'; end if;
  else raise exception 'Ce signalement n''est pas possible.'; end if;
  if (select count(*) from public.signalements s where s.auteur_id = v and s.created_at > now() - interval '1 day') >= 10 then
    raise exception 'Vous avez déjà envoyé beaucoup de signalements aujourd''hui. Écrivez-nous depuis la page Contact.'; end if;
  insert into public.signalements (auteur_id, cible_id, sens, auteur, auteur_email, cible, cible_email, motif, texte)
  select v, p_cible, case when r = 'eleve' then 'eleve_prof' else 'prof_eleve' end,
    coalesce(nullif(trim(concat_ws(' ', a.prenom, a.nom)), ''), 'Sans nom'), ua.email::text,
    coalesce(nullif(trim(concat_ws(' ', coalesce(t.prenom_affiche, b.prenom), b.nom)), ''), 'Sans nom'), ub.email::text,
    trim(p_motif), trim(p_texte)
  from (select 1) z
  left join public.profiles a on a.id = v left join auth.users ua on ua.id = v
  left join public.profiles b on b.id = p_cible left join auth.users ub on ub.id = p_cible
  left join public.teachers t on t.id = p_cible;
end $$;
revoke all on function public.signaler(uuid, text, text) from public, anon;
grant execute on function public.signaler(uuid, text, text) to authenticated;

-- Un élève bloqué ne peut plus réserver, acheter de forfait ni écrire. Ses cours déjà réservés ne changent pas.
create or replace function public.refuser_eleve_bloque()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  v := case when tg_table_name = 'messages' then (to_jsonb(new) ->> 'sender_id')::uuid else (to_jsonb(new) ->> 'student_id')::uuid end;
  if exists (select 1 from public.eleves_bloques b where b.student_id = v) then
    raise exception 'Votre compte est bloqué. Pour en savoir plus, écrivez-nous depuis la page Contact.'; end if;
  return new;
end $$;
revoke all on function public.refuser_eleve_bloque() from public, anon, authenticated;
drop trigger if exists eleve_bloque_cours on public.lessons;
create trigger eleve_bloque_cours before insert on public.lessons for each row execute function public.refuser_eleve_bloque();
drop trigger if exists eleve_bloque_forfait on public.forfaits;
create trigger eleve_bloque_forfait before insert on public.forfaits for each row execute function public.refuser_eleve_bloque();
drop trigger if exists eleve_bloque_message on public.messages;
create trigger eleve_bloque_message before insert on public.messages for each row execute function public.refuser_eleve_bloque();

commit;
