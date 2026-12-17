-- Трекер здоровья (bio-hacker.one/tracker/). Выполнить один раз в Supabase → SQL Editor → Run.
-- Можно запускать повторно: ничего не ломается.

create table if not exists public.hh_profiles (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  name text not null default '',
  email text not null default '',
  created_at timestamptz not null default now()
);

alter table public.hh_profiles add column if not exists email text not null default '';

create table if not exists public.hh_entries (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  kind text not null check (kind in ('food','drink','sport','sleep','stool')),
  at timestamptz not null,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists hh_entries_user_at on public.hh_entries (user_id, at desc);

create table if not exists public.hh_admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

create or replace function public.hh_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.hh_admins where user_id = auth.uid());
$$;

alter table public.hh_profiles enable row level security;
alter table public.hh_entries enable row level security;
alter table public.hh_admins enable row level security;

-- Доступ для вошедших пользователей (новые проекты Supabase не дают его сами).
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.hh_profiles to authenticated;
grant select, insert, update, delete on public.hh_entries to authenticated;
grant execute on function public.hh_is_admin() to authenticated;

drop policy if exists hh_profiles_own on public.hh_profiles;
create policy hh_profiles_own on public.hh_profiles for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists hh_profiles_admin on public.hh_profiles;
create policy hh_profiles_admin on public.hh_profiles for select to authenticated using (public.hh_is_admin());

drop policy if exists hh_entries_own on public.hh_entries;
create policy hh_entries_own on public.hh_entries for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists hh_entries_admin on public.hh_entries;
create policy hh_entries_admin on public.hh_entries for select to authenticated using (public.hh_is_admin());

drop policy if exists hh_admins_self on public.hh_admins;
create policy hh_admins_self on public.hh_admins for select to authenticated using (user_id = auth.uid());

-- Фото еды: закрытая папка, у каждого своя подпапка (id пользователя).
insert into storage.buckets (id, name, public, file_size_limit)
values ('hh-photos', 'hh-photos', false, 5242880)
on conflict (id) do nothing;

drop policy if exists hh_photos_own on storage.objects;
create policy hh_photos_own on storage.objects for all to authenticated
  using (bucket_id = 'hh-photos' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'hh-photos' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists hh_photos_admin on storage.objects;
create policy hh_photos_admin on storage.objects for select to authenticated
  using (bucket_id = 'hh-photos' and public.hh_is_admin());

-- Сделать себя админом: сначала зарегистрируйтесь в трекере, затем замените
-- ВАША_ПОЧТА на свою почту и выполните эту строку отдельно:
-- insert into public.hh_admins (user_id) select id from auth.users where email = 'ВАША_ПОЧТА' on conflict do nothing;
