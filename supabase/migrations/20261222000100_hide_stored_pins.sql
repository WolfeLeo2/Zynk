-- Signed-in people could read pin_hash and pin_lookup, and a 6-digit PIN can be
-- worked out from them. The app never reads either column.
--
-- Deploy create-staff-user, update-staff-user and reset-staff-password first:
-- the old versions use select('*') as the signed-in person, which this refuses.
--
-- A column added to profiles later must be granted here too, if the app reads it.
REVOKE SELECT ON public.profiles FROM anon, authenticated;
GRANT SELECT (
  id, user_id, tenant_id, branch_id, role, permissions, display_name,
  profile_picture_url, phone, address, status, pin_set_at, created_at, updated_at
) ON public.profiles TO authenticated;
