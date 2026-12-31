-- Talk International : le prof ou l'école fixe librement son prix. Plus de maximum ; 1 € au minimum, car Stripe refuse un paiement de moins de 0,50 € (un cours de 30 min vaut la moitié du prix).
-- À lancer dans Supabase (SQL Editor). N'efface aucune donnée. Peut être relancé sans risque.
begin;
alter table public.teachers drop constraint if exists teachers_prix_heure_check;
alter table public.teachers add constraint teachers_prix_heure_check check (prix_heure >= 1);
do $$ declare d text; o oid := (select oid from pg_proc where pronamespace = 'public'::regnamespace and proname = 'ecole_prix'); begin
  d := pg_get_functiondef(o);
  d := replace(d, 'p_prix<5 or p_prix>200', 'p_prix<1');
  d := replace(d, 'Indiquez un prix entre 5 et 200 €.', 'Le prix doit être d''''au moins 1 €.');
  execute d;
end $$;
commit;
select pg_get_constraintdef(oid) as prix, (select prosrc like '%p_prix<1 then%' and prosrc not like '%200%' from pg_proc where proname = 'ecole_prix') as ecole from pg_constraint where conname = 'teachers_prix_heure_check';
