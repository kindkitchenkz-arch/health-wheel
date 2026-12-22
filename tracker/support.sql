-- Трекер здоровья: «Поддержка» — переписка клиента со специалистом (22 дек 2026).
-- Выполнить один раз в Supabase → SQL Editor → Run. Можно запускать повторно.
-- Нужна tracker/schema.sql (таблицы hh_admins, hh_profiles и функция hh_is_admin).
-- Специалист (кто отвечает) — строки в hh_admins, тот же список, что и «Клиенты».
-- Уведомления идут через hh_reminders (tracker/push.sql); если её нет — переписка работает без уведомлений.

create table if not exists public.hh_support_messages (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  from_admin     boolean not null default false,
  author_id      uuid default auth.uid() references auth.users(id) on delete set null,
  body           text not null default '' check (char_length(body) <= 5000),
  screenshot     text check (screenshot is null or char_length(screenshot) <= 1500000),
  has_screenshot boolean generated always as (screenshot is not null) stored,
  lang           text,
  created_at     timestamptz not null default now()
);
create index if not exists hh_support_messages_user on public.hh_support_messages (user_id, created_at);

create table if not exists public.hh_support_threads (
  user_id         uuid primary key references auth.users(id) on delete cascade,
  email           text,
  name            text,
  lang            text not null default 'ru',
  last_at         timestamptz,
  last_body       text,
  last_from_admin boolean not null default false,
  user_read_at    timestamptz,
  admin_read_at   timestamptz,
  resolved        boolean not null default false
);

revoke all on public.hh_support_messages, public.hh_support_threads from anon, authenticated;
grant select on public.hh_support_messages, public.hh_support_threads to authenticated;
grant insert (user_id, from_admin, body, screenshot, lang) on public.hh_support_messages to authenticated;

alter table public.hh_support_messages enable row level security;
alter table public.hh_support_threads enable row level security;

drop policy if exists hh_support_messages_read on public.hh_support_messages;
create policy hh_support_messages_read on public.hh_support_messages for select to authenticated
  using (user_id = auth.uid() or public.hh_is_admin());
drop policy if exists hh_support_messages_write on public.hh_support_messages;
create policy hh_support_messages_write on public.hh_support_messages for insert to authenticated
  with check (author_id = auth.uid() and (
    (user_id = auth.uid() and not from_admin) or (from_admin and public.hh_is_admin())));
drop policy if exists hh_support_threads_read on public.hh_support_threads;
create policy hh_support_threads_read on public.hh_support_threads for select to authenticated
  using (user_id = auth.uid() or public.hh_is_admin());

-- Новое сообщение: обновить сводку переписки и положить уведомление.
create or replace function public.hh_support_new() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  nm text; em text; lg text; short text; a uuid;
begin
  select p.name, p.email into nm, em from hh_profiles p where p.user_id = new.user_id;
  short := left(case when new.body = '' and new.screenshot is not null then '📷' else new.body end, 140);
  if not new.from_admin then
    lg := coalesce(nullif(new.lang, ''), 'ru');
    insert into hh_support_threads as t (user_id, email, name, lang, last_at, last_body, last_from_admin, user_read_at, resolved)
    values (new.user_id, em, nm, lg, new.created_at, short, false, new.created_at, false)
    on conflict (user_id) do update set email = excluded.email, name = excluded.name, lang = excluded.lang,
      last_at = excluded.last_at, last_body = excluded.last_body, last_from_admin = false,
      user_read_at = excluded.user_read_at, resolved = false;
  else
    insert into hh_support_threads as t (user_id, email, name, last_at, last_body, last_from_admin, admin_read_at)
    values (new.user_id, em, nm, new.created_at, short, true, new.created_at)
    on conflict (user_id) do update set last_at = excluded.last_at, last_body = excluded.last_body,
      last_from_admin = true, admin_read_at = excluded.admin_read_at;
    select t.lang into lg from hh_support_threads t where t.user_id = new.user_id;
  end if;

  if to_regclass('public.hh_reminders') is not null then
    if new.from_admin then
      execute 'insert into hh_reminders (user_id, id, at, title, body, url) values ($1, $2, now(), $3, $4, $5)
               on conflict (user_id, id) do nothing'
        using new.user_id, 'support~' || new.id,
          case lg when 'en' then 'Reply from support' when 'de' then 'Antwort vom Support' else 'Ответ поддержки' end,
          short, '/tracker/?support=1';
    else
      for a in select h.user_id from hh_admins h where h.user_id <> new.user_id loop
        execute 'insert into hh_reminders (user_id, id, at, title, body, url) values ($1, $2, now(), $3, $4, $5)
                 on conflict (user_id, id) do nothing'
          using a, 'support~' || new.id, 'Поддержка: ' || coalesce(nullif(nm, ''), em, 'клиент'),
            short, '/tracker/?support=' || new.user_id;
      end loop;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists hh_support_new on public.hh_support_messages;
create trigger hh_support_new after insert on public.hh_support_messages
  for each row execute function public.hh_support_new();

-- Отметка «прочитано»: клиент — свою переписку, специалист — любую.
create or replace function public.hh_support_mark_read(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_user = auth.uid() then
    update hh_support_threads set user_read_at = now() where user_id = p_user;
  elsif hh_is_admin() then
    update hh_support_threads set admin_read_at = now() where user_id = p_user;
  end if;
end $$;

-- «Отметить решённым» / «Открыть снова» — только специалист.
create or replace function public.hh_support_set_resolved(p_user uuid, p_value boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not hh_is_admin() then raise exception 'forbidden'; end if;
  update hh_support_threads set resolved = p_value where user_id = p_user;
end $$;

revoke all on function public.hh_support_new() from public, anon, authenticated;
revoke all on function public.hh_support_mark_read(uuid), public.hh_support_set_resolved(uuid, boolean) from public, anon;
grant execute on function public.hh_support_mark_read(uuid), public.hh_support_set_resolved(uuid, boolean) to authenticated;
