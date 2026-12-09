# BMPL — Kalendarz wydarzeń (prototyp do testów)

Prototyp wspólnego kalendarza wydarzeń: widok wewnętrzny dla zespołu (planowanie, zatwierdzanie, zadania, budżet) i publiczny dla uczestników.

## Jak wejść

- Hasło dostępu (przeglądanie): przekazywane testerom osobno.
- Hasło developera odblokowuje edycję; zna je tylko developer.

## Ważne ograniczenia wersji testowej

- Dane zapisują się tylko w przeglądarce każdej osoby (localStorage). Testerzy nie widzą nawzajem swoich zmian.
- Hasła to bramka w przeglądarce, nie prawdziwe zabezpieczenie: osoba znająca się na technice może ją obejść. Nie wpisuj prawdziwych danych osobowych.
- Data „dzisiaj” jest stała (15.11.2026), dane są przykładowe.

## Aktualizacja

Cała aplikacja to jeden plik `index.html`. Zmiana pliku w repozytorium automatycznie aktualizuje stronę (GitHub Pages) w ciągu 1–2 minut.
