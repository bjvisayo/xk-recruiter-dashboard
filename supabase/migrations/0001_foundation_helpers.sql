-- XK Recruiter Dashboard
-- Migration 0001: foundation helpers
--
-- This migration intentionally contains no business tables, RLS policies,
-- Storage objects, or workflow-specific functions.

-- Reference counters are scoped by reference type and UTC calendar year.
-- last_value is the last number allocated for that scope; the first
-- allocation therefore returns 1.
CREATE TABLE public.reference_counters (
  reference_type text NOT NULL,
  reference_year integer NOT NULL,
  last_value integer NOT NULL DEFAULT 0,
  CONSTRAINT reference_counters_pkey
    PRIMARY KEY (reference_type, reference_year),
  CONSTRAINT reference_counters_type_check
    CHECK (reference_type IN ('job', 'application')),
  CONSTRAINT reference_counters_year_check
    CHECK (reference_year BETWEEN 1 AND 9999),
  CONSTRAINT reference_counters_value_check
    CHECK (last_value BETWEEN 0 AND 999999)
);

COMMENT ON TABLE public.reference_counters IS
  'Migration-owned UTC-year counters for database-generated job and application references.';
COMMENT ON COLUMN public.reference_counters.reference_type IS
  'Reference namespace: job or application.';
COMMENT ON COLUMN public.reference_counters.reference_year IS
  'Four-digit UTC calendar year for this reference namespace.';
COMMENT ON COLUMN public.reference_counters.last_value IS
  'Last allocated six-digit value; allocation is atomic and never based on row counts.';

-- Counter rows are implementation state and are not a client-facing table.
REVOKE ALL ON TABLE public.reference_counters FROM PUBLIC;
REVOKE ALL ON TABLE public.reference_counters FROM anon, authenticated, service_role;

-- Shared trigger helper for mutable records that contain updated_at.
-- timestamptz values represent an absolute instant; now() is stored without
-- converting it through a session-local timestamp type.
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = pg_catalog.now();
  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.set_updated_at() IS
  'Migration-owned trigger helper that refreshes updated_at with the current UTC instant.';

-- Allocate the next number for one reference namespace/year. The INSERT ...
-- ON CONFLICT DO UPDATE statement takes a row-level lock on the counter row,
-- making concurrent allocations serialize safely in PostgreSQL.
CREATE OR REPLACE FUNCTION public.allocate_reference_number(
  p_reference_type text,
  p_reference_year integer
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_next_value integer;
BEGIN
  IF p_reference_type NOT IN ('job', 'application') THEN
    RAISE EXCEPTION 'Unsupported reference type: %', p_reference_type
      USING ERRCODE = '22023';
  END IF;

  IF p_reference_year NOT BETWEEN 1 AND 9999 THEN
    RAISE EXCEPTION 'Reference year must be between 1 and 9999: %', p_reference_year
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.reference_counters (
    reference_type,
    reference_year,
    last_value
  )
  VALUES (p_reference_type, p_reference_year, 1)
  ON CONFLICT (reference_type, reference_year)
  DO UPDATE
    SET last_value = public.reference_counters.last_value + 1
    WHERE public.reference_counters.last_value < 999999
  RETURNING last_value INTO v_next_value;

  IF v_next_value IS NULL THEN
    RAISE EXCEPTION 'Reference counter exhausted for %/%',
      p_reference_type, p_reference_year
      USING ERRCODE = '22003';
  END IF;

  RETURN v_next_value;
END;
$$;

COMMENT ON FUNCTION public.allocate_reference_number(text, integer) IS
  'Migration-owned atomic counter allocator for one reference type and UTC year.';

-- Generate a job reference using the UTC calendar year at allocation time.
CREATE OR REPLACE FUNCTION public.generate_job_ref()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_year integer := extract(year FROM (pg_catalog.clock_timestamp() AT TIME ZONE 'UTC'))::integer;
  v_number integer;
BEGIN
  v_number := public.allocate_reference_number('job', v_year);
  RETURN pg_catalog.format('JOB-%s-%s', v_year, pg_catalog.lpad(v_number::text, 6, '0'));
END;
$$;

COMMENT ON FUNCTION public.generate_job_ref() IS
  'Migration-owned generator for JOB-YYYY-NNNNNN references using the UTC year.';

-- Generate an application reference using the UTC calendar year at allocation
-- time. The function is usable in the same transaction as the parent insert.
CREATE OR REPLACE FUNCTION public.generate_application_ref()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_year integer := extract(year FROM (pg_catalog.clock_timestamp() AT TIME ZONE 'UTC'))::integer;
  v_number integer;
BEGIN
  v_number := public.allocate_reference_number('application', v_year);
  RETURN pg_catalog.format('APP-%s-%s', v_year, pg_catalog.lpad(v_number::text, 6, '0'));
END;
$$;

COMMENT ON FUNCTION public.generate_application_ref() IS
  'Migration-owned generator for APP-YYYY-NNNNNN references using the UTC year.';

-- These helpers are intended to be called by narrowly scoped server-side
-- operations or later table-owned defaults/triggers, not arbitrary clients.
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.allocate_reference_number(text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.generate_job_ref() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.generate_application_ref() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.allocate_reference_number(text, integer) FROM anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.generate_job_ref() FROM anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.generate_application_ref() FROM anon, authenticated, service_role;

