-- BMPL kalendarz: pełne usuwanie kont przez administratora
-- Usuwa konto logowania (auth.users) razem z profilem (kaskada). Ten sam e-mail można potem zarejestrować ponownie.
create or replace function public.admin_delete_user(target uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t public.profiles%rowtype;
begin
  if not public.is_admin() then raise exception 'Konta usuwa tylko administrator'; end if;
  if target = auth.uid() then raise exception 'Nie możesz usunąć własnego konta'; end if;
  select * into t from public.profiles where id = target;
  if found then
    if t.protected then raise exception 'Tego głównego administratora nie można usunąć'; end if;
    if t.owner then raise exception 'Głównego administratora usuwa się tylko w bazie danych'; end if;
    if t.admin and not public.is_owner() then raise exception 'Administratora może usunąć tylko główny administrator'; end if;
  end if;
  delete from auth.users where id = target;
end $$;
revoke all on function public.admin_delete_user(uuid) from public, anon;
grant execute on function public.admin_delete_user(uuid) to authenticated;
