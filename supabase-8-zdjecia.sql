-- BMPL kalendarz: zdjęcia profilowe (małe JPEG zapisane w profilu, ok. 15 kB)
alter table public.profiles add column if not exists avatar text;
alter table public.profiles drop constraint if exists avatar_size;
alter table public.profiles add constraint avatar_size check (avatar is null or (length(avatar) < 150000 and avatar like 'data:image/%'));
