-- Talk International : bouton « maintenance » dans l'administration. Seul l'administrateur principal peut fermer ou ouvrir le site.
-- À lancer une fois dans Supabase (SQL Editor). Le site reste fermé après le lancement. Peut être relancé sans risque : l'état choisi est gardé.
begin;
alter table public.settings add column if not exists ferme boolean not null default true;

-- Lue par toutes les pages, même sans compte : ne dit que « ouvert » ou « fermé »
create or replace function public.site_ferme()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select s.ferme from public.settings s where s.id = 1), true)
$$;
revoke all on function public.site_ferme() from public;
grant execute on function public.site_ferme() to anon, authenticated;

create or replace function public.fermer_site(p_ferme boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if public.est_proprietaire() is not true then raise exception 'Réservé à l''administrateur.'; end if;
  if p_ferme is null then raise exception 'Choix manquant.'; end if;
  update public.settings set ferme = p_ferme where id = 1;
  if not found then raise exception 'Réglages introuvables.'; end if;
  return p_ferme;
end $$;
revoke all on function public.fermer_site(boolean) from public, anon;
grant execute on function public.fermer_site(boolean) to authenticated;
commit;
