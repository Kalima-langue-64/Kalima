-- Talk International : suspendre quelques jours, bannir ou supprimer un prof ou un élève.
-- À lancer une fois dans Supabase (SQL Editor). N'efface aucune donnée existante.
begin;

-- Élèves : fin de suspension (vide = sans date de fin) et bannissement
alter table public.eleves_bloques add column if not exists jusqu_au timestamptz;
alter table public.eleves_bloques add column if not exists banni boolean not null default false;
grant select, insert, update, delete on public.eleves_bloques to service_role;

create or replace function public.refuser_eleve_bloque()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v uuid; b record;
begin
  v := case when tg_table_name = 'messages' then (to_jsonb(new) ->> 'sender_id')::uuid else (to_jsonb(new) ->> 'student_id')::uuid end;
  select * into b from public.eleves_bloques x where x.student_id = v and (x.jusqu_au is null or x.jusqu_au > now());
  if found then
    if b.jusqu_au is not null then
      raise exception 'Votre compte est suspendu jusqu''au %. Pour en savoir plus, écrivez-nous depuis la page Contact.', to_char(b.jusqu_au at time zone 'Europe/Paris', 'DD/MM/YYYY à HH24:MI'); end if;
    raise exception 'Votre compte est bloqué. Pour en savoir plus, écrivez-nous depuis la page Contact.'; end if;
  return new;
end $$;
revoke all on function public.refuser_eleve_bloque() from public, anon, authenticated;

-- Profs : date de fin d'une suspension
create table if not exists public.suspensions_prof (
  teacher_id uuid primary key references public.teachers(id) on delete cascade,
  jusqu_au timestamptz not null
);
alter table public.suspensions_prof enable row level security;
revoke all on public.suspensions_prof from public, anon, authenticated;
grant select on public.suspensions_prof to authenticated;
grant select, insert, update, delete on public.suspensions_prof to service_role;
drop policy if exists suspensions_prof_admin on public.suspensions_prof;
create policy suspensions_prof_admin on public.suspensions_prof for select to authenticated using ((select public.is_admin()));

-- Dès que le prof n'est plus suspendu, l'ancienne date de fin est oubliée
create or replace function public.oublier_suspension()
returns trigger language plpgsql security definer set search_path = '' as $$
begin delete from public.suspensions_prof s where s.teacher_id = new.id; return new; end $$;
revoke all on function public.oublier_suspension() from public, anon, authenticated;
drop trigger if exists suspension_finie on public.teachers;
create trigger suspension_finie after update of statut on public.teachers for each row
  when (old.statut = 'suspendu' and new.statut <> 'suspendu') execute function public.oublier_suspension();

-- Toutes les 5 minutes : remettre en ligne les profs dont la suspension est finie
create or replace function public.finir_suspensions()
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  update public.teachers t set statut = 'valide', motif_refus = null
  from public.suspensions_prof s where s.teacher_id = t.id and s.jusqu_au <= now() and t.statut = 'suspendu';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.finir_suspensions() from public, anon, authenticated;

-- Supprimer un élève : seulement s'il n'a jamais rien payé (sinon l'historique des paiements doit être gardé)
create or replace function public.admin_supprimer_eleve(p_eleve uuid, p_confirme boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Réservé à l''administrateur.'; end if;
  if not exists (select 1 from public.profiles p where p.id = p_eleve and p.role::text = 'eleve') then raise exception 'Élève introuvable.'; end if;
  if exists (select 1 from public.lessons l where l.student_id = p_eleve and l.prix > 0 and (l.paye or l.stripe_session_id is not null))
     or exists (select 1 from public.forfaits f where f.student_id = p_eleve) then return jsonb_build_object('historique', true, 'supprime', false); end if;
  if not p_confirme then return jsonb_build_object('historique', false, 'supprime', false); end if;
  delete from public.lessons l where l.student_id = p_eleve;
  delete from public.eleves_bloques b where b.student_id = p_eleve;
  delete from auth.users u where u.id = p_eleve;
  return jsonb_build_object('historique', false, 'supprime', true);
end $$;
revoke all on function public.admin_supprimer_eleve(uuid, boolean) from public, anon;
grant execute on function public.admin_supprimer_eleve(uuid, boolean) to authenticated;

select cron.schedule('talk-fin-suspensions', '*/5 * * * *', 'select public.finir_suspensions()');
commit;
