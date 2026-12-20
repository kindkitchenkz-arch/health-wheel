-- Трекер здоровья: напоминание «Как вы себя чувствуете?» через 30 минут после еды (web push).
-- Выполнить один раз в Supabase → SQL Editor → Run. Можно запускать повторно.
-- Отправляет тот же Cloudflare Worker, что и напоминания Plan Space (worker/index.ts в репозитории Plan Space),
-- теми же ключами из planspace_private. Таблицы трекера отдельные, чтобы напоминания не смешивались.

create table if not exists public.hh_push_subs (
  endpoint   text primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  p256dh     text not null,
  auth       text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.hh_reminders (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  id      text not null,
  at      timestamptz not null,
  title   text not null,
  body    text not null default '',
  url     text not null default '/tracker/',
  sent_at timestamptz,
  primary key (user_id, id)
);

revoke all on public.hh_push_subs, public.hh_reminders from anon;
grant select, insert, update, delete on public.hh_push_subs, public.hh_reminders to authenticated;
alter table public.hh_push_subs enable row level security;
alter table public.hh_reminders enable row level security;
drop policy if exists hh_push_subs_own on public.hh_push_subs;
create policy hh_push_subs_own on public.hh_push_subs for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists hh_reminders_own on public.hh_reminders;
create policy hh_reminders_own on public.hh_reminders for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create or replace function public.hh_push_due(secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare out jsonb;
begin
  if not push_secret_ok(secret) then raise exception 'forbidden'; end if;
  delete from hh_reminders where at < now() - interval '2 days';
  with due as (
    update hh_reminders set sent_at = now()
    where sent_at is null and at <= now() and at > now() - interval '3 hours'
    returning user_id, id, title, body, url
  )
  select jsonb_build_object(
    'vapid', (select jsonb_object_agg(key, value) from planspace_private where key like 'vapid_%'),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object('id', d.id, 'title', d.title, 'body', d.body, 'url', d.url,
                                          'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth))
      from due d join hh_push_subs s on s.user_id = d.user_id), '[]'::jsonb))
  into out;
  return out;
end $$;

create or replace function public.hh_push_drop(secret text, endpoint_url text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not push_secret_ok(secret) then raise exception 'forbidden'; end if;
  delete from hh_push_subs where endpoint = endpoint_url;
end $$;

revoke all on function public.hh_push_due(text), public.hh_push_drop(text, text) from public;
grant execute on function public.hh_push_due(text), public.hh_push_drop(text, text) to anon;
