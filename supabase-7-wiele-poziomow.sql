-- BMPL kalendarz: kilka poziomów dostępu dla jednej osoby (uprawnienia się sumują)
-- access = poziom główny, extra_access = dodatkowe poziomy nadane przez administratora.
alter table public.profiles add column if not exists extra_access text[] not null default '{}';

-- nowa osoba nie może sama nadać sobie dodatkowych poziomów
create or replace function public.profile_extra_reset() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() then new.extra_access := '{}'; end if;
  return new;
end $$;
drop trigger if exists profile_extra_reset on public.profiles;
create trigger profile_extra_reset before insert on public.profiles for each row execute function public.profile_extra_reset();

-- edycja wydarzeń: wystarczy dowolny poziom inny niż „Tylko podgląd”
create or replace function public.is_editor() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.profiles where id = auth.uid() and status = 'active'
     and (admin or access <> 'viewer' or exists(select 1 from unnest(coalesce(extra_access,'{}')) x where x <> 'viewer'))) $$;

create or replace function public.profile_guard() returns trigger language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is not null then
    if tg_op = 'UPDATE' then
      if new.owner is distinct from old.owner then raise exception 'Głównych administratorów zmienia się tylko w bazie danych'; end if;
      if new.admin is distinct from old.admin and not public.is_owner() then raise exception 'Uprawnienia administratora nadają tylko główni administratorzy'; end if;
      if old.owner and not public.is_owner() and new.status is distinct from old.status then raise exception 'Nie można zmienić statusu głównego administratora'; end if;
      if old.id = uid and not public.is_admin() and (new.access is distinct from old.access or new.extra_access is distinct from old.extra_access or new.status is distinct from old.status) then raise exception 'Nie możesz zmienić własnego dostępu'; end if;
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

create or replace function public.lvl_name(a text) returns text language sql immutable as $$
  select case a when 'board' then 'Board — zatwierdzanie' when 'planner' then 'Planista' when 'coord' then 'Koordynator wydarzeń'
    when 'consult' then 'Nauczyciel / konsultant' when 'finance' then 'Finanse' when 'comms' then 'Komunikacja' when 'local' then 'Lokalny organizator'
    when 'collab' then 'Współpracownik' when 'viewer' then 'Tylko podgląd' else a end $$;

create or replace function public.approvers() returns table(id uuid, email text, name text) language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.name from public.profiles p
  where p.status = 'active' and (p.admin or exists(select 1 from unnest(array[p.access] || coalesce(p.extra_access,'{}')) x
     where coalesce((select s.pm -> x ->> 2 from public.settings s where s.id = 1), case when x = 'board' then 'y' end) = 'y'))
$$;

create or replace function public.notify_profiles() returns trigger language plpgsql security definer set search_path = public as $$
declare a record; actor uuid := auth.uid(); lvl text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      for a in select p.id, p.email, p.name from public.profiles p where p.admin and p.status = 'active' and p.id <> new.id loop
        perform public.mail(a.email, a.name, 'Nowa osoba czeka na dostęp: ' || new.name,
          '<p><b>' || h(new.name) || '</b> (' || h(new.email) || coalesce(', ' || nullif(h(new.city),''), '') || ') prosi o dostęp do kalendarza wewnętrznego.</p>'
          || coalesce('<p>Wiadomość: „' || nullif(h(new.msg),'') || '”</p>', '')
          || '<p>Zatwierdź lub odrzuć zgłoszenie w Ustawieniach → Wnioski o dostęp.</p>', actor, a.id);
      end loop;
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    if old.id is distinct from actor then
      perform public.mail(old.email, old.name,
        case when old.status = 'pending' then 'Zgłoszenie do kalendarza nie zostało przyjęte' else 'Twoje konto w kalendarzu zostało usunięte' end,
        case when old.status = 'pending' then '<p>Twoje zgłoszenie do kalendarza wewnętrznego Bhakti Marga Polska nie zostało przyjęte. Jeśli to pomyłka, skontaktuj się z administratorem lub zgłoś się ponownie.</p>'
             else '<p>Administrator usunął Twoje konto w kalendarzu Bhakti Marga Polska wraz z danymi logowania. W razie potrzeby możesz założyć nowe konto z tego samego adresu e-mail.</p>' end);
    end if;
    return old;
  end if;
  -- UPDATE: tylko zmiany dokonane przez kogoś innego
  if new.id = actor then return new; end if;
  lvl := (select string_agg(public.lvl_name(x), ' + ') from unnest(array[new.access] || coalesce(new.extra_access,'{}')) x);
  if old.status = 'pending' and new.status = 'active' then
    perform public.mail(new.email, new.name, 'Masz dostęp do kalendarza Bhakti Marga Polska',
      '<p>Twoje zgłoszenie zostało zatwierdzone. Możesz się zalogować i korzystać z kalendarza wewnętrznego.</p><p>Poziom dostępu: <b>' || h(lvl) || '</b>'
      || case when new.admin then ', z uprawnieniami administratora' else '' end || '.</p>');
    return new;
  end if;
  if old.status <> 'blocked' and new.status = 'blocked' then
    perform public.mail(new.email, new.name, 'Twój dostęp do kalendarza został zablokowany',
      '<p>Administrator zablokował Twój dostęp do kalendarza wewnętrznego. Jeśli uważasz, że to pomyłka, skontaktuj się z administratorem.</p>');
    return new;
  end if;
  if old.status = 'blocked' and new.status = 'active' then
    perform public.mail(new.email, new.name, 'Twój dostęp do kalendarza został przywrócony',
      '<p>Administrator przywrócił Twój dostęp do kalendarza wewnętrznego. Możesz się znowu zalogować.</p>');
    return new;
  end if;
  if new.status = 'active' and new.admin and not old.admin then
    perform public.mail(new.email, new.name, 'Otrzymujesz uprawnienia administratora',
      '<p>Nadano Ci uprawnienia administratora kalendarza. Możesz teraz zatwierdzać nowe osoby i zarządzać zespołem w Ustawieniach.</p>');
  elsif new.status = 'active' and old.admin and not new.admin then
    perform public.mail(new.email, new.name, 'Zmiana uprawnień w kalendarzu',
      '<p>Odebrano Ci uprawnienia administratora kalendarza. Twoje konto i poziom dostępu pozostają bez zmian.</p>');
  end if;
  if new.status = 'active' and (new.access is distinct from old.access or new.extra_access is distinct from old.extra_access) then
    perform public.mail(new.email, new.name, 'Zmiana poziomu dostępu w kalendarzu',
      '<p>Twoje poziomy dostępu zostały zmienione na: <b>' || h(lvl) || '</b>.</p>');
  end if;
  return new;
exception when others then raise warning 'powiadomienie pominięte: %', sqlerrm; return coalesce(new, old);
end $$;
