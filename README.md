# BMPL — Kalendarz wydarzeń (wersja testowa)

Wspólny kalendarz wydarzeń: widok wewnętrzny dla zespołu (planowanie, zatwierdzanie, zadania, budżet) i publiczny dla uczestników.

Adres: https://akdesignworkshop-design.github.io/bmpl-kalendarz/

## Jak to działa

- Dane zapisują się we wspólnej bazie Supabase (region Frankfurt, UE) i widzi je cały zespół.
- Konta: „Dołącz do zespołu” → administrator zatwierdza w Ustawieniach → osoba loguje się e-mailem i hasłem.
- Pierwsza zarejestrowana osoba automatycznie zostaje administratorem.
- Kalendarz publiczny pokazuje tylko zatwierdzone wydarzenia i tylko pola publiczne.
- Na czas testów stronę zabezpiecza dodatkowe hasło wejścia (stała `TEST_GATE` w `index.html`, `null` wyłącza).

## Pliki

- `index.html` — cała aplikacja (konfiguracja Supabase na początku skryptu; klucz publishable jest publiczny z założenia).
- `supabase.sql` — tabele i reguły dostępu; uruchamia się w Supabase → SQL Editor.

## Ograniczenia wersji testowej

- Darmowy plan Supabase: projekt usypia po 7 dniach bez aktywności i nie ma automatycznych kopii zapasowych. Przed startem dla wszystkich: plan Pro.
- Szczegółowe uprawnienia (np. kto może zatwierdzać) są sprawdzane w aplikacji; baza pilnuje: kto jest członkiem zespołu, kto administratorem, co jest publiczne.
