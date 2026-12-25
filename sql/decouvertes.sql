-- Talk International : trois échanges découverte gratuits par élève, avec trois profs différents. Ensuite, les cours sont payants.
-- À lancer une fois dans Supabase (SQL Editor). Ne modifie aucun cours existant.
begin;
create or replace function public.limiter_decouvertes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.type <> 'decouverte' then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('decouverte' || new.student_id::text, 0));
  if (select count(distinct l.teacher_id) from public.lessons l where l.student_id = new.student_id and l.type = 'decouverte' and l.statut <> 'annule') >= 3 then
    raise exception 'Vous avez déjà utilisé vos 3 échanges découverte gratuits. Vous pouvez réserver un cours de 30 minutes à moitié prix.'; end if;
  return new;
end $$;
revoke all on function public.limiter_decouvertes() from public, anon, authenticated;
drop trigger if exists limite_decouvertes on public.lessons;
create trigger limite_decouvertes before insert on public.lessons for each row execute function public.limiter_decouvertes();
commit;
