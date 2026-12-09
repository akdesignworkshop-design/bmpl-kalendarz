-- BMPL kalendarz: edytowalna tabela "Poziomy dostępu"
-- Macierz uprawnień zapisana w settings.pm (null = wartości domyślne z aplikacji).
-- Zmieniać ją mogą tylko administratorzy (istniejąca polityka update na settings).
alter table public.settings add column if not exists pm jsonb;
