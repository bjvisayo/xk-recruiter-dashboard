-- XK Recruiter Dashboard
-- Migration 0002: profiles and agency settings
--
-- This migration intentionally contains no RLS policies, Storage objects,
-- authentication configuration, or later-phase tables.

-- One profile belongs to one authenticated staff account. Staff deletion is
-- restricted so historical attribution is preserved; deactivation is the
-- supported lifecycle operation.
CREATE TABLE public.profiles (
  id uuid NOT NULL,
  full_name text NOT NULL,
  email text NOT NULL,
  role text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT profiles_pkey
    PRIMARY KEY (id),
  CONSTRAINT profiles_auth_user_fkey
    FOREIGN KEY (id)
    REFERENCES auth.users (id)
    ON DELETE RESTRICT,
  CONSTRAINT profiles_full_name_check
    CHECK (pg_catalog.btrim(full_name) <> ''),
  CONSTRAINT profiles_email_check
    CHECK (pg_catalog.btrim(email) <> ''),
  CONSTRAINT profiles_role_check
    CHECK (role IN ('admin', 'recruiter'))
);

-- Email syntax validation belongs to the application/server validation
-- boundary; the database enforces only a required, non-empty value here.

CREATE INDEX profiles_email_idx
  ON public.profiles (email);

CREATE TRIGGER profiles_set_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

REVOKE ALL ON TABLE public.profiles FROM PUBLIC;
REVOKE ALL ON TABLE public.profiles FROM anon, authenticated, service_role;

-- The fixed singleton key and UNIQUE constraint enforce at most one agency
-- settings record per deployment. Application onboarding creates the record;
-- this migration does not seed one.
CREATE TABLE public.agency_settings (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  singleton_key text NOT NULL DEFAULT 'agency',
  agency_name text NOT NULL,
  logo_path text,
  primary_color text NOT NULL,
  accent_color text NOT NULL,
  contact_email text NOT NULL,
  contact_phone text,
  website_url text,
  timezone text NOT NULL,
  default_cv_max_bytes bigint NOT NULL DEFAULT 10485760,
  default_ai_provider text NOT NULL DEFAULT 'gemini',
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT agency_settings_pkey
    PRIMARY KEY (id),
  CONSTRAINT agency_settings_singleton_key_key
    UNIQUE (singleton_key),
  CONSTRAINT agency_settings_singleton_key_check
    CHECK (singleton_key = 'agency'),
  CONSTRAINT agency_settings_agency_name_check
    CHECK (pg_catalog.btrim(agency_name) <> ''),
  CONSTRAINT agency_settings_primary_color_check
    CHECK (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  CONSTRAINT agency_settings_accent_color_check
    CHECK (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
  CONSTRAINT agency_settings_contact_email_check
    CHECK (pg_catalog.btrim(contact_email) <> ''),
  CONSTRAINT agency_settings_timezone_check
    CHECK (pg_catalog.btrim(timezone) <> ''),
  CONSTRAINT agency_settings_cv_size_check
    CHECK (default_cv_max_bytes > 0),
  CONSTRAINT agency_settings_provider_check
    CHECK (default_ai_provider = 'gemini')
);

CREATE TRIGGER agency_settings_set_updated_at
  BEFORE UPDATE ON public.agency_settings
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

REVOKE ALL ON TABLE public.agency_settings FROM PUBLIC;
REVOKE ALL ON TABLE public.agency_settings FROM anon, authenticated, service_role;

