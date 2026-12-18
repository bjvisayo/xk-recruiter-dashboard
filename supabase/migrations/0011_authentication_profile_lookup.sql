-- XK Recruiter Dashboard
-- Migration 0011: trusted application-server profile lookup
--
-- Migrations 0001-0010 revoke direct profile-table access from application
-- roles. The authenticated application server therefore needs one narrow RPC
-- to load the profile associated with the already verified Auth user.

CREATE OR REPLACE FUNCTION public.read_profile_for_auth_user(
  p_auth_user_id uuid
)
RETURNS TABLE (
  id uuid,
  full_name text,
  email text,
  role text,
  is_active boolean
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT p.id, p.full_name, p.email, p.role, p.is_active
    FROM public.profiles AS p
   WHERE p.id = p_auth_user_id;
$function$;

REVOKE ALL ON FUNCTION public.read_profile_for_auth_user(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_profile_for_auth_user(uuid)
  TO service_role;
