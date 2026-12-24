-- Parents edit their wake-up phone after onboarding.
-- RLS already allows a user to update their own profiles row
-- ("profiles self update") and a family parent to write caregivers
-- ("caregivers parent write"). authenticated currently has SELECT only
-- on both tables, so those writes fail with 42501 until these grants exist.
--
-- profiles: update only phone_e164.
-- caregivers: update only phone_e164, plus insert so a missing parent
-- caregiver row can be created with alert_enabled.

grant update (phone_e164) on table public.profiles to authenticated;
grant insert on table public.caregivers to authenticated;
grant update (phone_e164) on table public.caregivers to authenticated;
