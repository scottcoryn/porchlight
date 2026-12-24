-- Least-privilege Data API grants for Porchlight.
--
-- After Supabase stopped auto-exposing new public tables (default for projects
-- created after 2026-05-30, and for tables created after the 2026-10-30 rollout),
-- CREATE TABLE no longer grants anon, authenticated, or service_role. RLS cannot
-- run until the role has a table privilege, so PostgREST returns 42501
-- "permission denied for table …".
--
-- create-family authenticates the caller JWT, then writes with service_role.
-- Those inserts failed because service_role had no grant on families, which is
-- why public.families stayed empty. iOS bootstrap reads family_members as
-- authenticated and failed the same way.
--
-- anon stays fully revoked. Family create/join, heartbeats, device tokens,
-- extensions, and escalation writes stay on Edge Functions using service_role.

grant usage on schema public to authenticated, service_role;

revoke all on table public.profiles from anon, public, authenticated;
revoke all on table public.families from anon, public, authenticated;
revoke all on table public.family_members from anon, public, authenticated;
revoke all on table public.teens from anon, public, authenticated;
revoke all on table public.curfew_overrides from anon, public, authenticated;
revoke all on table public.nights from anon, public, authenticated;
revoke all on table public.heartbeats from anon, public, authenticated;
revoke all on table public.extension_requests from anon, public, authenticated;
revoke all on table public.escalations from anon, public, authenticated;
revoke all on table public.device_tokens from anon, public, authenticated;
revoke all on table public.sleep_report_reads from anon, public, authenticated;
revoke all on table public.morning_report_sends from anon, public, authenticated;
revoke all on table public.home_locations from anon, public, authenticated;
revoke all on table public.caregivers from anon, public, authenticated;
revoke all on table public.teen_caregiver_routes from anon, public, authenticated;
revoke all on table public.alert_events from anon, public, authenticated;

-- iOS reads these tables as authenticated. RLS still scopes rows to the family.
grant select on table public.profiles to authenticated;
grant select on table public.families to authenticated;
grant select on table public.family_members to authenticated;
grant select on table public.teens to authenticated;
grant select on table public.curfew_overrides to authenticated;
grant select on table public.nights to authenticated;
grant select on table public.heartbeats to authenticated;
grant select on table public.extension_requests to authenticated;
grant select on table public.home_locations to authenticated;
grant select on table public.caregivers to authenticated;
grant select on table public.teen_caregiver_routes to authenticated;

-- Direct iOS writes that already have matching RLS policies.
grant update on table public.family_members to authenticated;
grant update on table public.teens to authenticated;
grant insert, update, delete on table public.curfew_overrides to authenticated;
grant insert, update on table public.nights to authenticated;
grant insert, update on table public.home_locations to authenticated;
grant insert, update on table public.teen_caregiver_routes to authenticated;

-- Edge Functions verify the caller JWT, then use service_role. service_role
-- bypasses RLS, so it receives only the tables those functions touch.
grant select, insert, update, delete on table public.profiles to service_role;
grant select, insert, update, delete on table public.families to service_role;
grant select, insert, update, delete on table public.family_members to service_role;
grant select, insert, update, delete on table public.teens to service_role;
grant select, insert, update, delete on table public.curfew_overrides to service_role;
grant select, insert, update, delete on table public.nights to service_role;
grant select, insert, update, delete on table public.heartbeats to service_role;
grant select, insert, update, delete on table public.extension_requests to service_role;
grant select, insert, update, delete on table public.escalations to service_role;
grant select, insert, update, delete on table public.device_tokens to service_role;
grant select, insert, update, delete on table public.sleep_report_reads to service_role;
grant select, insert, update, delete on table public.morning_report_sends to service_role;
grant select, insert, update, delete on table public.home_locations to service_role;
grant select, insert, update, delete on table public.caregivers to service_role;
grant select, insert, update, delete on table public.teen_caregiver_routes to service_role;
grant select, insert, update, delete on table public.alert_events to service_role;

grant execute on function public.is_family_member(uuid) to authenticated, service_role;
grant execute on function public.is_family_parent(uuid) to authenticated, service_role;
grant execute on function public.current_family_id() to authenticated, service_role;
grant execute on function public.generate_invite_code() to service_role;

revoke execute on function public.is_family_member(uuid) from anon, public;
revoke execute on function public.is_family_parent(uuid) from anon, public;
revoke execute on function public.current_family_id() from anon, public;
revoke execute on function public.generate_invite_code() from anon, public, authenticated;
