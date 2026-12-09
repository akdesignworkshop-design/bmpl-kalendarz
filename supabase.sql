-- BMPL Kalendarz: baza danych. Wklej całość w Supabase → SQL Editor → Run.
-- Można uruchomić ponownie: nie usuwa danych.

create table if not exists public.profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null, email text, phone text, city text, msg text,
  req text, access text not null default 'collab', admin boolean not null default false,
  status text not null default 'pending', role text default '', color text,
  granted_by uuid, granted_at text, approved_by uuid, approved_at text,
  created_at timestamptz not null default now());

create table if not exists public.events(
  id text primary key, status int not null default 0, cancelled boolean not null default false,
  data jsonb not null, updated_at timestamptz not null default now(), updated_by uuid);

create table if not exists public.signups(
  id bigint generated always as identity primary key,
  event_id text not null references public.events(id) on delete cascade,
  name text not null, email text not null, created_at timestamptz not null default now());

create table if not exists public.settings(
  id int primary key default 1 check (id = 1), reg_open boolean not null default true);
insert into public.settings(id) values (1) on conflict do nothing;

-- Funkcje pomocnicze
create or replace function public.is_member() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.profiles where id = auth.uid() and status = 'active') $$;
create or replace function public.is_editor() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.profiles where id = auth.uid() and status = 'active' and (access <> 'viewer' or admin)) $$;
create or replace function public.is_admin() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.profiles where id = auth.uid() and status = 'active' and admin) $$;
create or replace function public.is_public_event(eid text) returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.events where id = eid and status >= 2 and not cancelled) $$;

-- Nowe konto: pierwsza osoba zostaje administratorem, kolejne czekają na akceptację
create or replace function public.profile_defaults() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists(select 1 from public.profiles) then
    new.admin := true; new.status := 'active'; new.access := coalesce(nullif(new.req, ''), 'coord'); new.role := 'Administrator';
  else
    if not coalesce((select reg_open from public.settings where id = 1), true) then
      raise exception 'Rejestracja jest obecnie zamknięta';
    end if;
    new.admin := false; new.status := 'pending'; new.access := coalesce(nullif(new.req, ''), 'collab');
  end if;
  new.granted_by := null; new.approved_by := null;
  return new;
end $$;
drop trigger if exists profile_defaults on public.profiles;
create trigger profile_defaults before insert on public.profiles for each row execute function public.profile_defaults();

-- Musi pozostać co najmniej jeden administrator
create or replace function public.profile_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.admin and old.status = 'active' and (tg_op = 'DELETE' or not new.admin or new.status <> 'active')
     and not exists(select 1 from public.profiles where admin and status = 'active' and id <> old.id) then
    raise exception 'Musi pozostać co najmniej jeden administrator';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
drop trigger if exists profile_guard on public.profiles;
create trigger profile_guard before update or delete on public.profiles for each row execute function public.profile_guard();

-- Reguły dostępu (RLS)
alter table public.profiles enable row level security;
alter table public.events enable row level security;
alter table public.signups enable row level security;
alter table public.settings enable row level security;

drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select to authenticated using (id = auth.uid() or public.is_member());
drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles for insert to authenticated with check (id = auth.uid());
drop policy if exists "profiles admin update" on public.profiles;
create policy "profiles admin update" on public.profiles for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "profiles admin delete" on public.profiles;
create policy "profiles admin delete" on public.profiles for delete to authenticated using (public.is_admin());

drop policy if exists "events read" on public.events;
create policy "events read" on public.events for select to authenticated using (public.is_member());
drop policy if exists "events insert" on public.events;
create policy "events insert" on public.events for insert to authenticated with check (public.is_editor());
drop policy if exists "events update" on public.events;
create policy "events update" on public.events for update to authenticated using (public.is_editor()) with check (public.is_editor());
drop policy if exists "events delete" on public.events;
create policy "events delete" on public.events for delete to authenticated using (public.is_admin());

drop policy if exists "signups insert" on public.signups;
create policy "signups insert" on public.signups for insert to anon, authenticated with check (public.is_public_event(event_id));
drop policy if exists "signups read" on public.signups;
create policy "signups read" on public.signups for select to authenticated using (public.is_member());

drop policy if exists "settings read" on public.settings;
create policy "settings read" on public.settings for select to anon, authenticated using (true);
drop policy if exists "settings admin update" on public.settings;
create policy "settings admin update" on public.settings for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- Kalendarz publiczny: tylko zatwierdzone wydarzenia i tylko pola publiczne
create or replace view public.public_events as
select id, jsonb_build_object(
  'id', id, 'status', status, 'cancelled', cancelled,
  'name', data->'name', 'start', data->'start', 'end', data->'end', 'time', data->'time',
  'form', data->'form', 'city', data->'city', 'place', data->'place', 'desc', data->'desc',
  'audience', data->'audience', 'type', data->'type', 'info', data->'info', 'reg', data->'reg',
  'rescheduled', data->'rescheduled') as data
from public.events where status >= 2;
grant select on public.public_events to anon, authenticated;

grant select, insert, update, delete on public.profiles, public.events, public.settings to authenticated;
grant select on public.settings to anon;
grant insert on public.signups to anon, authenticated;
grant select on public.signups to authenticated;

-- Zmiany na żywo
do $$ begin
  begin alter publication supabase_realtime add table public.events; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.profiles; exception when duplicate_object then null; end;
end $$;
