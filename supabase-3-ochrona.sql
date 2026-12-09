-- BMPL Kalendarz, krok 3: chroniony główny administrator (nie można go zablokować, usunąć ani odebrać mu uprawnień).
alter table public.profiles add column if not exists protected boolean not null default false;
update public.profiles set protected = true, owner = true, admin = true, status = 'active' where id = 'e3924851-d8f6-4b27-b9c4-cf413af60274';

create or replace function public.profile_protect() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null then
    if tg_op = 'DELETE' then
      if old.protected then raise exception 'Tego głównego administratora nie można usunąć'; end if;
      return old;
    end if;
    if new.protected is distinct from old.protected then raise exception 'Ochronę konta zmienia się tylko w bazie danych'; end if;
    if old.protected and (not new.admin or not new.owner or new.status <> 'active') then
      raise exception 'Tego głównego administratora nie można zablokować ani odebrać mu uprawnień';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
drop trigger if exists profile_protect on public.profiles;
create trigger profile_protect before update or delete on public.profiles for each row execute function public.profile_protect();

select name, email, admin, owner, protected, status from public.profiles;
