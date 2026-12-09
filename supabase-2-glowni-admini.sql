-- BMPL Kalendarz, krok 2: główni administratorzy.
-- Tylko główni administratorzy nadają i odbierają uprawnienia administratora.
-- Adresy z tabeli owner_emails po rejestracji od razu zostają głównymi administratorami.

alter table public.profiles add column if not exists owner boolean not null default false;

create table if not exists public.owner_emails(email text primary key);
alter table public.owner_emails enable row level security; -- brak reguł: niewidoczna dla aplikacji
insert into public.owner_emails(email) values ('deviki108@gmail.com'), ('mandakini@bhaktimarga.pl') on conflict do nothing;

-- Obecny administrator (pierwsze konto) zostaje głównym administratorem
update public.profiles set owner = true where admin and status = 'active';

create or replace function public.is_owner() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.profiles where id = auth.uid() and status = 'active' and owner) $$;

create or replace function public.profile_defaults() returns trigger language plpgsql security definer set search_path = public as $$
declare real_email text;
begin
  select email into real_email from auth.users where id = new.id;
  new.email := coalesce(real_email, new.email);
  new.granted_by := null; new.approved_by := null;
  if not exists(select 1 from public.profiles)
     or exists(select 1 from public.owner_emails o where lower(o.email) = lower(new.email)) then
    new.admin := true; new.owner := true; new.status := 'active';
    new.access := coalesce(nullif(new.req, ''), 'coord'); new.role := 'Główny administrator';
  else
    if not coalesce((select reg_open from public.settings where id = 1), true) then
      raise exception 'Rejestracja jest obecnie zamknięta';
    end if;
    new.admin := false; new.owner := false; new.status := 'pending'; new.access := coalesce(nullif(new.req, ''), 'collab');
  end if;
  return new;
end $$;

create or replace function public.profile_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is not null then
    if tg_op = 'UPDATE' then
      if new.owner is distinct from old.owner then raise exception 'Głównych administratorów zmienia się tylko w bazie danych'; end if;
      if new.admin is distinct from old.admin and not public.is_owner() then raise exception 'Uprawnienia administratora nadają tylko główni administratorzy'; end if;
      if old.owner and not public.is_owner() and new.status is distinct from old.status then raise exception 'Nie można zmienić statusu głównego administratora'; end if;
      if old.id = uid and not public.is_admin() and (new.access is distinct from old.access or new.status is distinct from old.status) then raise exception 'Nie możesz zmienić własnego dostępu'; end if;
      new.email := old.email;
    else
      if old.owner and not public.is_owner() then raise exception 'Nie można usunąć głównego administratora'; end if;
    end if;
  end if;
  if old.admin and old.status = 'active' and (tg_op = 'DELETE' or not new.admin or new.status <> 'active')
     and not exists(select 1 from public.profiles where admin and status = 'active' and id <> old.id) then
    raise exception 'Musi pozostać co najmniej jeden administrator';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

-- Każdy może poprawić własne dane (imię, telefon, miejscowość)
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

select name, email, admin, owner, status from public.profiles;
