-- Porchlight V1 schema, RLS, and helper functions.

create extension if not exists "pgcrypto";

create type public.member_role as enum ('parent', 'teen');
create type public.night_status as enum (
  'pending',
  'nudge_sent',
  'grace_hold',
  'arrived_on_time',
  'arrived_during_grace',
  'missed',
  'escalating',
  'acknowledged',
  'arrived_late'
);
create type public.extension_status as enum ('pending', 'approved', 'declined');
create type public.call_outcome as enum (
  'answered_acked',
  'answered_no_ack',
  'no_answer',
  'busy',
  'failed'
);

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '',
  phone_e164 text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null default 'Our family',
  home_address text,
  home_lat double precision,
  home_lng double precision,
  geofence_radius_m integer not null default 150 check (geofence_radius_m between 50 and 500),
  grace_minutes integer not null default 8 check (grace_minutes between 5 and 10),
  timezone text not null default 'America/Los_Angeles',
  invite_code text not null unique,
  twilio_alert_number text,
  created_by uuid not null references public.profiles (id),
  created_at timestamptz not null default now()
);

create table public.family_members (
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role public.member_role not null,
  parent_slot smallint check (parent_slot in (1, 2)),
  joined_at timestamptz not null default now(),
  primary key (family_id, user_id),
  unique (family_id, parent_slot)
);

create table public.teens (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  family_id uuid not null references public.families (id) on delete cascade,
  weeknight_curfew time not null default '22:00',
  weekend_curfew time not null default '23:30',
  on_time_streak integer not null default 0,
  created_at timestamptz not null default now()
);

create table public.curfew_overrides (
  id uuid primary key default gen_random_uuid(),
  teen_id uuid not null references public.teens (user_id) on delete cascade,
  night_date date not null,
  curfew_time time not null,
  reason text,
  created_by uuid not null references public.profiles (id),
  created_at timestamptz not null default now(),
  unique (teen_id, night_date)
);

create table public.nights (
  id uuid primary key default gen_random_uuid(),
  teen_id uuid not null references public.teens (user_id) on delete cascade,
  family_id uuid not null references public.families (id) on delete cascade,
  night_date date not null,
  effective_curfew_at timestamptz not null,
  status public.night_status not null default 'pending',
  arrived_at timestamptz,
  nudge_sent_at timestamptz,
  offline_warning_sent_at timestamptz,
  grace_started_at timestamptz,
  extension_minutes integer not null default 0,
  quiet_arrival boolean not null default false,
  created_at timestamptz not null default now(),
  unique (teen_id, night_date)
);

create table public.heartbeats (
  id uuid primary key default gen_random_uuid(),
  teen_id uuid not null references public.teens (user_id) on delete cascade,
  recorded_at timestamptz not null default now(),
  lat double precision,
  lng double precision,
  previous_lat double precision,
  previous_lng double precision,
  heading double precision,
  speed_mps double precision,
  accuracy_m double precision,
  battery_percent integer check (battery_percent between 0 and 100),
  location_enabled boolean not null default true,
  source text not null default 'app'
);

create index heartbeats_teen_recorded_idx on public.heartbeats (teen_id, recorded_at desc);

create table public.extension_requests (
  id uuid primary key default gen_random_uuid(),
  teen_id uuid not null references public.teens (user_id) on delete cascade,
  night_id uuid not null references public.nights (id) on delete cascade,
  requested_minutes integer not null default 15,
  status public.extension_status not null default 'pending',
  responded_by uuid references public.profiles (id),
  responded_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.escalations (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null unique references public.nights (id) on delete cascade,
  started_at timestamptz,
  push_sent_at timestamptz,
  parent1_call_at timestamptz,
  parent2_call_at timestamptz,
  parent1_call_sid text,
  parent2_call_sid text,
  parent1_call_outcome public.call_outcome,
  parent2_call_outcome public.call_outcome,
  acknowledged_at timestamptz,
  acknowledged_by uuid references public.profiles (id)
);

create table public.device_tokens (
  user_id uuid not null references public.profiles (id) on delete cascade,
  token text not null,
  platform text not null default 'ios',
  updated_at timestamptz not null default now(),
  primary key (user_id, token)
);

create table public.sleep_report_reads (
  parent_id uuid not null references public.profiles (id) on delete cascade,
  night_date date not null,
  read_at timestamptz not null default now(),
  primary key (parent_id, night_date)
);

create or replace function public.is_family_member(fid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.family_members
    where family_id = fid and user_id = auth.uid()
  );
$$;

create or replace function public.is_family_parent(fid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.family_members
    where family_id = fid and user_id = auth.uid() and role = 'parent'
  );
$$;

create or replace function public.current_family_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select family_id from public.family_members where user_id = auth.uid() limit 1;
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1), 'Family member')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

create or replace function public.generate_invite_code()
returns text
language plpgsql
as $$
declare
  alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  code text := '';
  i integer;
begin
  for i in 1..6 loop
    code := code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return code;
end;
$$;

alter table public.profiles enable row level security;
alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.teens enable row level security;
alter table public.curfew_overrides enable row level security;
alter table public.nights enable row level security;
alter table public.heartbeats enable row level security;
alter table public.extension_requests enable row level security;
alter table public.escalations enable row level security;
alter table public.device_tokens enable row level security;
alter table public.sleep_report_reads enable row level security;

create policy "profiles self read" on public.profiles
  for select using (
    id = auth.uid()
    or exists (
      select 1 from public.family_members me
      join public.family_members them on them.family_id = me.family_id
      where me.user_id = auth.uid() and them.user_id = profiles.id
    )
  );

create policy "profiles self update" on public.profiles
  for update using (id = auth.uid()) with check (id = auth.uid());

create policy "families member read" on public.families
  for select using (public.is_family_member(id));

create policy "families parent update" on public.families
  for update using (public.is_family_parent(id)) with check (public.is_family_parent(id));

create policy "members read family" on public.family_members
  for select using (public.is_family_member(family_id));

create policy "teens read family" on public.teens
  for select using (public.is_family_member(family_id));

create policy "teens parent update" on public.teens
  for update using (public.is_family_parent(family_id)) with check (public.is_family_parent(family_id));

create policy "overrides family read" on public.curfew_overrides
  for select using (
    exists (
      select 1 from public.teens t
      where t.user_id = curfew_overrides.teen_id and public.is_family_member(t.family_id)
    )
  );

create policy "overrides parent write" on public.curfew_overrides
  for all using (
    exists (
      select 1 from public.teens t
      where t.user_id = curfew_overrides.teen_id and public.is_family_parent(t.family_id)
    )
  ) with check (
    exists (
      select 1 from public.teens t
      where t.user_id = curfew_overrides.teen_id and public.is_family_parent(t.family_id)
    )
  );

create policy "nights family read" on public.nights
  for select using (public.is_family_member(family_id));

create policy "heartbeats teen insert" on public.heartbeats
  for insert with check (teen_id = auth.uid());

create policy "heartbeats family read" on public.heartbeats
  for select using (
    exists (
      select 1 from public.teens t
      where t.user_id = heartbeats.teen_id and public.is_family_member(t.family_id)
    )
  );

create policy "extensions family read" on public.extension_requests
  for select using (
    exists (
      select 1 from public.teens t
      where t.user_id = extension_requests.teen_id and public.is_family_member(t.family_id)
    )
  );

create policy "extensions teen insert" on public.extension_requests
  for insert with check (teen_id = auth.uid());

create policy "escalations family read" on public.escalations
  for select using (
    exists (
      select 1 from public.nights n
      where n.id = escalations.night_id and public.is_family_member(n.family_id)
    )
  );

create policy "device tokens self" on public.device_tokens
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy "sleep report self" on public.sleep_report_reads
  for all using (parent_id = auth.uid()) with check (parent_id = auth.uid());

-- Service role bypasses RLS. Edge Functions that mutate nights/escalations use the service role.
