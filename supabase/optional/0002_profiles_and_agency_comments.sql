-- Optional PostgreSQL documentation statements for Migration 0002.
-- This file is not part of the numbered migration sequence.

COMMENT ON TABLE public.profiles IS
  'Authenticated staff profiles for the single-agency deployment.';
COMMENT ON COLUMN public.profiles.id IS
  'Profile identity equal to the corresponding auth.users identity.';
COMMENT ON COLUMN public.profiles.role IS
  'Staff role constrained to admin or recruiter.';
COMMENT ON COLUMN public.profiles.is_active IS
  'Deactivation flag; inactive staff must lose access through later authorization policies.';

COMMENT ON TABLE public.agency_settings IS
  'At-most-one deployment branding and default configuration record; secrets are not stored here.';
COMMENT ON COLUMN public.agency_settings.singleton_key IS
  'Fixed singleton discriminator; only the agency value is permitted, and its UNIQUE constraint enforces at most one record.';
COMMENT ON COLUMN public.agency_settings.default_cv_max_bytes IS
  'Positive default maximum CV upload size in bytes; defaults to 10 MiB.';
COMMENT ON COLUMN public.agency_settings.default_ai_provider IS
  'Initial supported provider; provider credentials remain outside this table.';
