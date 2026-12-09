-- BMPL kalendarz: powiadomienia e-mail o akcjach (tylko do osób, których akcja dotyczy)
-- Reguły w triggerach wpisują maile do tabeli outbox; funkcja Edge "send-mail" wysyła je przez Brevo/Resend.
-- Osoba, która wykonała akcję, nie dostaje maila o własnym działaniu.

create extension if not exists pg_net;

create table if not exists public.outbox(
  id bigint generated always as identity primary key,
  to_email text not null, to_name text, subject text not null, html text not null,
  created_at timestamptz not null default now(), sent_at timestamptz, error text, attempts int not null default 0);
alter table public.outbox enable row level security; -- brak polityk: dostęp tylko dla serwera
grant select, update on public.outbox to service_role; -- funkcja send-mail czyta i oznacza wysłane

create or replace function public.h(t text) returns text language sql immutable as
$$ select replace(replace(replace(coalesce(t,''),'&','&amp;'),'<','&lt;'),'>','&gt;') $$;

-- wstawia jednego maila (pomija puste adresy i osobę wykonującą akcję)
create or replace function public.mail(p_email text, p_name text, p_subject text, p_body text, p_skip uuid default null, p_id uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare app text := 'https://akdesignworkshop-design.github.io/bmpl-kalendarz/';
begin
  if p_email is null or position('@' in p_email) = 0 then return; end if;
  if p_skip is not null and p_id is not null and p_skip = p_id then return; end if;
  insert into public.outbox(to_email, to_name, subject, html) values (lower(trim(p_email)), p_name, p_subject,
    '<div style="font-family:Arial,sans-serif;font-size:15px;line-height:1.55;color:#1d1f23;max-width:560px">'
    || '<p style="font-size:12px;letter-spacing:.14em;color:#1A2753;font-weight:bold">BHAKTI MARGA POLSKA · KALENDARZ</p>'
    || case when coalesce(p_name,'') <> '' then '<p>Jai Gurudev, ' || public.h(p_name) || '!</p>' else '<p>Jai Gurudev!</p>' end
    || p_body
    || '<p style="margin:26px 0"><a href="' || app || '" style="background:#1A2753;color:#fff;padding:11px 20px;border-radius:10px;text-decoration:none;font-weight:bold">Otwórz kalendarz</a></p>'
    || '<p style="font-size:12px;color:#8a8f98">Wiadomość wysłana automatycznie przez kalendarz Bhakti Marga Polska. Nie odpowiadaj na nią.</p></div>');
end $$;

-- osoby zatwierdzające wydarzenia: administratorzy + poziomy z prawem „Zatwierdzanie” = tak (tabela uprawnień)
create or replace function public.approvers() returns table(id uuid, email text, name text) language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.name from public.profiles p
  where p.status = 'active' and (p.admin or coalesce((select s.pm -> p.access ->> 2 from public.settings s where s.id = 1), case when p.access = 'board' then 'y' end) = 'y')
$$;

-- wysyłka: każdy nowy mail w outbox od razu woła funkcję Edge
create or replace function public.outbox_kick() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(url := 'https://cqqfaohzedyaqnzfqbmw.supabase.co/functions/v1/send-mail',
                        body := jsonb_build_object('id', new.id), headers := '{"Content-Type":"application/json"}'::jsonb);
  return new;
end $$;
drop trigger if exists outbox_kick on public.outbox;
create trigger outbox_kick after insert on public.outbox for each row execute function public.outbox_kick();

-- ===== konta =====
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
  lvl := case new.access when 'board' then 'Board — zatwierdzanie' when 'planner' then 'Planista' when 'coord' then 'Koordynator wydarzeń'
    when 'consult' then 'Nauczyciel / konsultant' when 'finance' then 'Finanse' when 'comms' then 'Komunikacja' when 'local' then 'Lokalny organizator'
    when 'collab' then 'Współpracownik' when 'viewer' then 'Tylko podgląd' else new.access end;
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
  if new.status = 'active' and new.access is distinct from old.access then
    perform public.mail(new.email, new.name, 'Zmiana poziomu dostępu w kalendarzu',
      '<p>Twój poziom dostępu został zmieniony na: <b>' || h(lvl) || '</b>.</p>');
  end if;
  return new;
exception when others then raise warning 'powiadomienie pominięte: %', sqlerrm; return coalesce(new, old);
end $$;
drop trigger if exists notify_profiles on public.profiles;
create trigger notify_profiles after insert or update or delete on public.profiles for each row execute function public.notify_profiles();

-- ===== wydarzenia =====
create or replace function public.ev_when(d jsonb) returns text language sql immutable as $$
  select case when d->>'start' ~ '^\d{4}-\d\d-\d\d' then to_char(left(d->>'start',10)::date, 'DD.MM.YYYY') else '' end
    || case when d->>'end' ~ '^\d{4}-\d\d-\d\d' and d->>'end' <> d->>'start' then ' – ' || to_char(left(d->>'end',10)::date, 'DD.MM.YYYY') else '' end
    || case when coalesce(d->>'time','') <> '' then ', ' || (d->>'time') else '' end
$$;

create or replace function public.notify_events() returns trigger language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid(); nm text := coalesce(new.data->>'name','(bez nazwy)'); r record; c uuid; oc uuid; wh text := public.ev_when(new.data);
begin
  begin c := (new.data->>'coord')::uuid; exception when others then c := null; end;
  if tg_op = 'UPDATE' then begin oc := (old.data->>'coord')::uuid; exception when others then oc := null; end; end if;

  -- zgłoszone do zatwierdzenia → zatwierdzający
  if new.status = 1 and not new.cancelled and (tg_op = 'INSERT' or old.status <> 1) then
    for r in select * from public.approvers() loop
      perform public.mail(r.email, r.name, 'Wydarzenie czeka na zatwierdzenie: ' || nm,
        '<p>Wydarzenie <b>' || h(nm) || '</b> (' || h(wh) || ') czeka na Twoje zatwierdzenie. Zatwierdzenie opublikuje je w kalendarzu publicznym.</p>', actor, r.id);
    end loop;
  end if;
  if tg_op = 'INSERT' then
    if c is not null then
      for r in select id, email, name from public.profiles where id = c loop
        perform public.mail(r.email, r.name, 'Jesteś koordynatorem wydarzenia: ' || nm,
          '<p>Przypisano Cię jako koordynatora wydarzenia <b>' || h(nm) || '</b> (' || h(wh) || ').</p>', actor, r.id);
      end loop;
    end if;
  end if;

  if tg_op = 'UPDATE' then
  -- zatwierdzone / odesłane → koordynator
  if old.status = 1 and new.status >= 2 and c is not null then
    for r in select id, email, name from public.profiles where id = c loop
      perform public.mail(r.email, r.name, 'Wydarzenie zatwierdzone: ' || nm,
        '<p>Wydarzenie <b>' || h(nm) || '</b> (' || h(wh) || ') zostało zatwierdzone i jest już widoczne w kalendarzu publicznym.</p>', actor, r.id);
    end loop;
  elsif old.status = 1 and new.status = 0 and c is not null then
    for r in select id, email, name from public.profiles where id = c loop
      perform public.mail(r.email, r.name, 'Wydarzenie wymaga poprawek: ' || nm,
        '<p>Wydarzenie <b>' || h(nm) || '</b> zostało odesłane do poprawek. Sprawdź uwagi w karcie wydarzenia i zgłoś je ponownie.</p>', actor, r.id);
    end loop;
  end if;

  -- nowy koordynator
  if c is not null and c is distinct from oc then
    for r in select id, email, name from public.profiles where id = c loop
      perform public.mail(r.email, r.name, 'Jesteś koordynatorem wydarzenia: ' || nm,
        '<p>Przypisano Cię jako koordynatora wydarzenia <b>' || h(nm) || '</b> (' || h(wh) || ').</p>', actor, r.id);
    end loop;
  end if;

  -- odwołanie / przywrócenie → koordynator, osoby z zadaniami, zapisani uczestnicy
  if new.cancelled is distinct from old.cancelled then
    for r in select distinct p.id, p.email, p.name from public.profiles p
             where p.status = 'active' and (p.id = c or p.id::text in (select t->>'owner' from jsonb_array_elements(coalesce(new.data->'stages','[]'::jsonb)) s, jsonb_array_elements(coalesce(s->'tasks','[]'::jsonb)) t)) loop
      perform public.mail(r.email, r.name, case when new.cancelled then 'Wydarzenie odwołane: ' else 'Wydarzenie przywrócone: ' end || nm,
        '<p>Wydarzenie <b>' || h(nm) || '</b> (' || h(wh) || ') zostało ' || case when new.cancelled then 'odwołane' else 'przywrócone' end || '.</p>', actor, r.id);
    end loop;
    if new.cancelled then
      for r in select distinct on (lower(email)) email, name from public.signups where event_id = new.id loop
        perform public.mail(r.email, r.name, 'Wydarzenie odwołane: ' || nm,
          '<p>Z przykrością informujemy, że wydarzenie <b>' || h(nm) || '</b> (' || h(wh) || '), na które się zapisałeś/zapisałaś, zostało odwołane.</p>');
      end loop;
    end if;
  end if;

  -- zmiana terminu opublikowanego wydarzenia → zapisani uczestnicy
  if not new.cancelled and new.status >= 2 and old.status >= 2
     and (new.data->>'start', new.data->>'end', new.data->>'time') is distinct from (old.data->>'start', old.data->>'end', old.data->>'time') then
    for r in select distinct on (lower(email)) email, name from public.signups where event_id = new.id loop
      perform public.mail(r.email, r.name, 'Zmiana terminu: ' || nm,
        '<p>Wydarzenie <b>' || h(nm) || '</b>, na które się zapisałeś/zapisałaś, ma nowy termin: <b>' || h(wh) || '</b>.</p>');
    end loop;
  end if;
  end if; -- UPDATE

  -- nowo przypisane zadania → osoba przypisana (jeden mail na osobę i wydarzenie)
  for r in
    with nt as (select t->>'owner' as owner, t->>'title' as title, t->>'id' as tid from jsonb_array_elements(coalesce(new.data->'stages','[]'::jsonb)) s, jsonb_array_elements(coalesce(s->'tasks','[]'::jsonb)) t),
         ot as (select t->>'owner' as owner, t->>'id' as tid from jsonb_array_elements(case when tg_op = 'UPDATE' then coalesce(old.data->'stages','[]'::jsonb) else '[]'::jsonb end) s, jsonb_array_elements(coalesce(s->'tasks','[]'::jsonb)) t)
    select p.id, p.email, p.name, string_agg('<li>' || h(nt.title) || '</li>', '' order by nt.title) as items
    from nt join public.profiles p on p.id::text = nt.owner and p.status = 'active'
    where not exists (select 1 from ot where ot.tid = nt.tid and ot.owner = nt.owner)
    group by p.id, p.email, p.name
  loop
    perform public.mail(r.email, r.name, 'Nowe zadania w wydarzeniu: ' || nm,
      '<p>Przypisano Ci zadania w wydarzeniu <b>' || h(nm) || '</b> (' || h(wh) || '):</p><ul>' || r.items || '</ul>', actor, r.id);
  end loop;
  return new;
exception when others then raise warning 'powiadomienie pominięte: %', sqlerrm; return coalesce(new, old);
end $$;
drop trigger if exists notify_events on public.events;
create trigger notify_events after insert or update on public.events for each row execute function public.notify_events();

-- ===== zapis uczestnika → potwierdzenie dla tej osoby =====
create or replace function public.notify_signups() returns trigger language plpgsql security definer set search_path = public as $$
declare e record;
begin
  select data into e from public.events where id = new.event_id;
  perform public.mail(new.email, new.name, 'Potwierdzenie zapisu: ' || coalesce(e.data->>'name',''),
    '<p>Dziękujemy za zapis na wydarzenie <b>' || h(e.data->>'name') || '</b> (' || h(public.ev_when(e.data)) || ').</p>'
    || case when coalesce(e.data->>'place','') <> '' then '<p>Miejsce: ' || h(e.data->>'place') || coalesce(', ' || nullif(h(e.data->>'city'),''), '') || '</p>' else '' end
    || '<p>Do zobaczenia!</p>');
  return new;
exception when others then raise warning 'powiadomienie pominięte: %', sqlerrm; return coalesce(new, old);
end $$;
drop trigger if exists notify_signups on public.signups;
create trigger notify_signups after insert on public.signups for each row execute function public.notify_signups();
