-- Optional parent morning Sleep Report push preferences and send tracking.

alter table public.family_members
  add column if not exists morning_report_push_enabled boolean not null default true,
  add column if not exists morning_report_time text not null default '07:00';

alter table public.family_members
  drop constraint if exists family_members_morning_report_time_format;

alter table public.family_members
  add constraint family_members_morning_report_time_format
  check (morning_report_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$');

create table if not exists public.morning_report_sends (
  parent_id uuid not null references public.profiles (id) on delete cascade,
  night_date date not null,
  sent_at timestamptz not null default now(),
  primary key (parent_id, night_date)
);

alter table public.morning_report_sends enable row level security;

drop policy if exists "morning report sends self read" on public.morning_report_sends;
create policy "morning report sends self read" on public.morning_report_sends
  for select using (parent_id = auth.uid());

drop policy if exists "members self update prefs" on public.family_members;
create policy "members self update prefs" on public.family_members
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid());
