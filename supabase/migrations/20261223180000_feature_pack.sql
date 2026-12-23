-- Per-teen homes, sleepover pins, caregiver routing, privacy mode, and leave-after-arrival.

alter type public.night_status add value if not exists 'left_after_arrival';

do $$
begin
  if not exists (select 1 from pg_type where typname = 'tracking_mode') then
    create type public.tracking_mode as enum ('always_on', 'curfew_window');
  end if;
end
$$;

create table if not exists public.home_locations (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  label text not null,
  address text,
  lat double precision not null,
  lng double precision not null,
  radius_m integer not null default 150 check (radius_m between 50 and 500),
  is_primary boolean not null default false,
  created_at timestamptz not null default now()
);

create unique index if not exists home_locations_one_primary_idx
  on public.home_locations (family_id)
  where is_primary;

alter table public.teens
  add column if not exists default_home_location_id uuid references public.home_locations (id) on delete set null,
  add column if not exists tracking_mode public.tracking_mode not null default 'always_on',
  add column if not exists privacy_window_minutes integer not null default 30,
  add column if not exists alert_on_leave_after_arrival boolean not null default true;

alter table public.teens
  drop constraint if exists teens_privacy_window_minutes_check;

alter table public.teens
  add constraint teens_privacy_window_minutes_check
  check (privacy_window_minutes between 10 and 120);

alter table public.nights
  add column if not exists override_destination_label text,
  add column if not exists override_destination_address text,
  add column if not exists override_lat double precision,
  add column if not exists override_lng double precision,
  add column if not exists override_radius_m integer,
  add column if not exists override_expires_at timestamptz,
  add column if not exists left_after_arrival_at timestamptz;

create table if not exists public.caregivers (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  display_name text not null,
  role text not null default 'Caregiver',
  phone_e164 text,
  alert_enabled boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.teen_caregiver_routes (
  id uuid primary key default gen_random_uuid(),
  teen_id uuid not null references public.teens (user_id) on delete cascade,
  home_location_id uuid references public.home_locations (id) on delete cascade,
  parent1_caregiver_id uuid references public.caregivers (id) on delete set null,
  parent2_caregiver_id uuid references public.caregivers (id) on delete set null,
  created_at timestamptz not null default now()
);

create unique index if not exists teen_caregiver_routes_default_idx
  on public.teen_caregiver_routes (teen_id)
  where home_location_id is null;

create unique index if not exists teen_caregiver_routes_home_idx
  on public.teen_caregiver_routes (teen_id, home_location_id)
  where home_location_id is not null;

create table if not exists public.alert_events (
  id uuid primary key default gen_random_uuid(),
  night_id uuid references public.nights (id) on delete cascade,
  teen_id uuid references public.teens (user_id) on delete cascade,
  event_type text not null,
  detail text,
  created_at timestamptz not null default now()
);

insert into public.home_locations (family_id, label, address, lat, lng, radius_m, is_primary)
select f.id, 'Primary Home', f.home_address, f.home_lat, f.home_lng, f.geofence_radius_m, true
from public.families f
where f.home_lat is not null
  and f.home_lng is not null
  and not exists (
    select 1 from public.home_locations h
    where h.family_id = f.id and h.is_primary
  );

alter table public.home_locations enable row level security;
alter table public.caregivers enable row level security;
alter table public.teen_caregiver_routes enable row level security;
alter table public.alert_events enable row level security;

drop policy if exists "homes family read" on public.home_locations;
create policy "homes family read" on public.home_locations
  for select using (public.is_family_member(family_id));

drop policy if exists "homes parent write" on public.home_locations;
create policy "homes parent write" on public.home_locations
  for all using (public.is_family_parent(family_id))
  with check (public.is_family_parent(family_id));

drop policy if exists "caregivers family read" on public.caregivers;
create policy "caregivers family read" on public.caregivers
  for select using (public.is_family_member(family_id));

drop policy if exists "caregivers parent write" on public.caregivers;
create policy "caregivers parent write" on public.caregivers
  for all using (public.is_family_parent(family_id))
  with check (public.is_family_parent(family_id));

drop policy if exists "routes family read" on public.teen_caregiver_routes;
create policy "routes family read" on public.teen_caregiver_routes
  for select using (
    exists (
      select 1 from public.teens t
      where t.user_id = teen_caregiver_routes.teen_id
        and public.is_family_member(t.family_id)
    )
  );

drop policy if exists "routes parent write" on public.teen_caregiver_routes;
create policy "routes parent write" on public.teen_caregiver_routes
  for all using (
    exists (
      select 1 from public.teens t
      where t.user_id = teen_caregiver_routes.teen_id
        and public.is_family_parent(t.family_id)
    )
  ) with check (
    exists (
      select 1 from public.teens t
      where t.user_id = teen_caregiver_routes.teen_id
        and public.is_family_parent(t.family_id)
    )
  );

drop policy if exists "alert events family read" on public.alert_events;
create policy "alert events family read" on public.alert_events
  for select using (
    exists (
      select 1 from public.teens t
      where t.user_id = alert_events.teen_id
        and public.is_family_member(t.family_id)
    )
  );

drop policy if exists "nights parent update" on public.nights;
create policy "nights parent update" on public.nights
  for update using (public.is_family_parent(family_id))
  with check (public.is_family_parent(family_id));
