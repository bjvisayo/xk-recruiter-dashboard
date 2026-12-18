-- XK Recruiter Dashboard
-- Migration 0009: integration synchronization 
--
-- This file is a draft of the v1.3 design. It must not be executed until the
-- deployment has verified the application-server RFC 8785 JCS boundary and
-- provisioned the trusted recovery invocation path described below.
--
-- The database stores the exact canonical JCS strings supplied by the trusted
-- application server and hashes their UTF-8 bytes. PostgreSQL is not assumed
-- to implement RFC 8785. The caller must validate RFC 8785, NFC normalization,
-- UTF-8 and the allowlisted JSON representation before invoking approval.
-- No CV text, full provider responses, credentials, secrets, claim tokens or
-- signed URLs are accepted in integration audit metadata.

-- Migrations 0001-0008 use UUID generation but do not establish digest().
-- SHA-256 hashing therefore has an explicit pgcrypto dependency.
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;

CREATE TABLE public.integration_destinations (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  agency_settings_id uuid NOT NULL,
  integration_key text NOT NULL,
  provider text NOT NULL DEFAULT 'google_sheets',
  destination_key text NOT NULL,
  display_name text NOT NULL,
  google_account_ref text NOT NULL,
  spreadsheet_id text NOT NULL,
  sheet_gid bigint NOT NULL,
  sheet_title text NOT NULL,
  destination_schema_version text NOT NULL DEFAULT 'sheets-v1',
  header_mapping jsonb NOT NULL DEFAULT '{}'::jsonb,
  column_positions jsonb NOT NULL DEFAULT '{}'::jsonb,
  write_range text NOT NULL DEFAULT 'A:K',
  write_mode text NOT NULL DEFAULT 'upsert_by_application_id',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CONSTRAINT integration_destinations_pkey PRIMARY KEY (id),
  CONSTRAINT integration_destinations_agency_fkey FOREIGN KEY (agency_settings_id)
    REFERENCES public.agency_settings(id) ON DELETE RESTRICT,
  CONSTRAINT integration_destinations_created_by_fkey FOREIGN KEY (created_by)
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT integration_destinations_identity_key
    UNIQUE (agency_settings_id, integration_key, destination_key),
  CONSTRAINT integration_destinations_id_key
    UNIQUE (id, integration_key),
  CONSTRAINT integration_destinations_provider_check
    CHECK (provider = 'google_sheets'),
  CONSTRAINT integration_destinations_schema_check CHECK (
    pg_catalog.btrim(destination_schema_version) <> ''
    AND pg_catalog.jsonb_typeof(header_mapping) = 'object'
    AND pg_catalog.jsonb_typeof(column_positions) = 'object'
    AND pg_catalog.btrim(write_range) <> ''
    AND write_mode IN ('upsert_by_application_id','append_deduplicated')
  ),
  CONSTRAINT integration_destinations_text_check CHECK (
    pg_catalog.btrim(integration_key) <> '' AND pg_catalog.char_length(integration_key) <= 128
    AND pg_catalog.btrim(destination_key) <> '' AND pg_catalog.char_length(destination_key) <= 128
    AND pg_catalog.btrim(display_name) <> '' AND pg_catalog.char_length(display_name) <= 256
    AND pg_catalog.btrim(google_account_ref) <> '' AND pg_catalog.char_length(google_account_ref) <= 256
    AND pg_catalog.btrim(spreadsheet_id) <> '' AND pg_catalog.char_length(spreadsheet_id) <= 256
    AND pg_catalog.btrim(sheet_title) <> '' AND pg_catalog.char_length(sheet_title) <= 256
  ),
  CONSTRAINT integration_destinations_gid_check CHECK (sheet_gid >= 0)
);

CREATE INDEX integration_destinations_lookup_idx
  ON public.integration_destinations (agency_settings_id, integration_key, is_active);
CREATE INDEX integration_destinations_target_idx
  ON public.integration_destinations (spreadsheet_id, sheet_gid);

CREATE TABLE public.integration_sync_tasks (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  destination_id uuid NOT NULL,
  integration_key text NOT NULL,
  application_id uuid NOT NULL,
  request_state text NOT NULL DEFAULT 'pending',
  operational_status text,
  active_sync boolean NOT NULL DEFAULT false,
  reconciliation_required boolean NOT NULL DEFAULT false,
  request_idempotency_key text NOT NULL,
  request_purpose text NOT NULL DEFAULT 'google_sheets_sync',
  approved_operation_idempotency_key text,
  requested_by uuid,
  requested_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  approved_by uuid,
  approved_at timestamptz,
  rejected_by uuid,
  rejected_at timestamptz,
  rejection_reason text,
  approved_payload jsonb,
  approved_payload_version text,
  approved_payload_hash text,
  approved_payload_jcs text,
  approved_assessment_id uuid,
  approved_override_id uuid,
  approved_destination_snapshot jsonb,
  approved_destination_snapshot_version text,
  approved_destination_snapshot_hash text,
  approved_destination_snapshot_jcs text,
  current_attempt_id uuid,
  current_attempt_number integer,
  current_provider_attempt_phase text,
  current_attempt_outcome text,
  current_attempt_prepared_at timestamptz,
  current_attempt_started_at timestamptz,
  last_reconciliation_id uuid,
  last_reconciliation_outcome text,
  destination_row_key text,
  attempt_count integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL DEFAULT 3,
  available_at timestamptz,
  last_error_code text,
  last_error_summary text,
  locked_at timestamptz,
  locked_by text,
  lease_expires_at timestamptz,
  claim_token uuid,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  completed_at timestamptz,
  CONSTRAINT integration_sync_tasks_pkey PRIMARY KEY (id),
  CONSTRAINT integration_sync_tasks_destination_fkey
    FOREIGN KEY (destination_id, integration_key)
    REFERENCES public.integration_destinations(id, integration_key) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_application_fkey
    FOREIGN KEY (application_id) REFERENCES public.applications(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_requested_by_fkey
    FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_approved_by_fkey
    FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_rejected_by_fkey
    FOREIGN KEY (rejected_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_approved_assessment_fkey
    FOREIGN KEY (approved_assessment_id) REFERENCES public.assessments(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_approved_override_fkey
    FOREIGN KEY (approved_override_id) REFERENCES public.assessment_overrides(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_tasks_state_check CHECK (
    request_state IN ('pending', 'approved', 'rejected')
    AND pg_catalog.btrim(request_purpose) <> '' AND pg_catalog.char_length(request_purpose) <= 128
    AND (operational_status IS NULL OR operational_status IN ('queued','processing','retry_wait','failed','synced'))
    AND (current_provider_attempt_phase IS NULL OR current_provider_attempt_phase IN ('prepared','started','completed'))
    AND (current_attempt_outcome IS NULL OR current_attempt_outcome IN ('not_attempted','confirmed_success','confirmed_failure','uncertain'))
    AND (last_reconciliation_outcome IS NULL OR last_reconciliation_outcome IN ('confirmed_applied','confirmed_not_applied','unresolved'))
  ),
  CONSTRAINT integration_sync_tasks_pending_shape_check CHECK (
    (request_state IN ('pending','rejected') AND operational_status IS NULL AND NOT active_sync AND NOT reconciliation_required)
    OR (request_state = 'approved' AND operational_status IS NOT NULL)
  ),
  CONSTRAINT integration_sync_tasks_approved_shape_check CHECK (
    request_state <> 'approved'
    OR (approved_at IS NOT NULL AND approved_by IS NOT NULL
        AND approved_payload IS NOT NULL AND approved_payload_version IS NOT NULL
        AND approved_payload_hash IS NOT NULL AND approved_payload_jcs IS NOT NULL
        AND approved_assessment_id IS NOT NULL
        AND approved_destination_snapshot IS NOT NULL
        AND approved_destination_snapshot_version IS NOT NULL
        AND approved_destination_snapshot_hash IS NOT NULL
        AND approved_destination_snapshot_jcs IS NOT NULL)
  ),
  CONSTRAINT integration_sync_tasks_active_shape_check CHECK (
    (reconciliation_required AND request_state = 'approved' AND operational_status = 'failed' AND active_sync)
    OR NOT reconciliation_required
  ),
  CONSTRAINT integration_sync_tasks_attempt_projection_check CHECK (
    (current_attempt_id IS NULL AND current_attempt_number IS NULL AND current_provider_attempt_phase IS NULL AND current_attempt_outcome IS NULL
      AND current_attempt_prepared_at IS NULL AND current_attempt_started_at IS NULL)
    OR (current_attempt_id IS NOT NULL AND current_attempt_number IS NOT NULL AND current_provider_attempt_phase IS NOT NULL
      AND current_attempt_prepared_at IS NOT NULL
      AND ((current_provider_attempt_phase = 'prepared' AND current_attempt_outcome IS NULL AND current_attempt_started_at IS NULL)
        OR (current_provider_attempt_phase = 'started' AND current_attempt_outcome IS NULL AND current_attempt_started_at IS NOT NULL)
        OR (current_provider_attempt_phase = 'completed' AND current_attempt_outcome IS NOT NULL
          AND (current_attempt_started_at IS NOT NULL OR current_attempt_outcome = 'not_attempted'))))
  ),
  CONSTRAINT integration_sync_tasks_attempt_count_check CHECK (attempt_count BETWEEN 0 AND max_attempts),
  CONSTRAINT integration_sync_tasks_max_attempts_check CHECK (max_attempts BETWEEN 1 AND 10),
  CONSTRAINT integration_sync_tasks_error_check CHECK (
    (last_error_code IS NULL OR pg_catalog.char_length(last_error_code) <= 128)
    AND (last_error_summary IS NULL OR pg_catalog.char_length(last_error_summary) <= 500)
  ),
  CONSTRAINT integration_sync_tasks_lease_shape_check CHECK (
    (operational_status = 'processing'
      AND locked_at IS NOT NULL AND locked_by IS NOT NULL
      AND lease_expires_at IS NOT NULL AND claim_token IS NOT NULL)
    OR (operational_status IS NULL OR operational_status IN ('queued','retry_wait','failed','synced'))
      AND locked_at IS NULL AND locked_by IS NULL
      AND lease_expires_at IS NULL AND claim_token IS NULL
  ),
  CONSTRAINT integration_sync_tasks_completed_shape_check CHECK (
    (operational_status = 'synced' AND completed_at IS NOT NULL)
    OR (operational_status IN ('queued','processing','retry_wait','failed') OR operational_status IS NULL) AND completed_at IS NULL
  )
);

CREATE UNIQUE INDEX integration_sync_tasks_request_key_uq
  ON public.integration_sync_tasks (request_idempotency_key);
CREATE UNIQUE INDEX integration_sync_tasks_approved_key_uq
  ON public.integration_sync_tasks (approved_operation_idempotency_key)
  WHERE approved_operation_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX integration_sync_tasks_active_operation_uq
  ON public.integration_sync_tasks (integration_key, destination_id, application_id)
  WHERE request_state = 'approved' AND active_sync;
CREATE INDEX integration_sync_tasks_claim_idx
  ON public.integration_sync_tasks (available_at, created_at, id)
  WHERE operational_status IN ('queued','retry_wait');
CREATE INDEX integration_sync_tasks_expired_lease_idx
  ON public.integration_sync_tasks (lease_expires_at, id)
  WHERE operational_status = 'processing';
CREATE INDEX integration_sync_tasks_application_idx
  ON public.integration_sync_tasks (application_id, created_at DESC);
CREATE INDEX integration_sync_tasks_reconciliation_idx
  ON public.integration_sync_tasks (reconciliation_required, created_at DESC)
  WHERE reconciliation_required;

CREATE TABLE public.integration_sync_attempts (
  id uuid NOT NULL,
  integration_sync_task_id uuid NOT NULL,
  attempt_number integer NOT NULL,
  worker_id text,
  attempt_phase text NOT NULL,
  prepared_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz NOT NULL,
  provider_outcome text NOT NULL,
  provider_attempt_reference text,
  provider_row_locator text,
  error_code text,
  error_summary text,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CONSTRAINT integration_sync_attempts_pkey PRIMARY KEY (id),
  CONSTRAINT integration_sync_attempts_task_fkey
    FOREIGN KEY (integration_sync_task_id) REFERENCES public.integration_sync_tasks(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_attempts_id_task_key UNIQUE (id, integration_sync_task_id),
  CONSTRAINT integration_sync_attempts_number_key UNIQUE (integration_sync_task_id, attempt_number),
  CONSTRAINT integration_sync_attempts_phase_check CHECK (attempt_phase IN ('prepared','started')),
  CONSTRAINT integration_sync_attempts_outcome_check CHECK (provider_outcome IN ('not_attempted','confirmed_success','confirmed_failure','uncertain')),
  CONSTRAINT integration_sync_attempts_timestamps_check CHECK (
    prepared_at IS NOT NULL AND (attempt_phase = 'prepared' OR started_at IS NOT NULL)
  ),
  CONSTRAINT integration_sync_attempts_not_attempted_check CHECK (
    provider_outcome <> 'not_attempted' OR (attempt_phase = 'prepared' AND started_at IS NULL)
  ),
  CONSTRAINT integration_sync_attempts_error_check CHECK (
    (error_code IS NULL OR pg_catalog.char_length(error_code) <= 128)
    AND (error_summary IS NULL OR pg_catalog.char_length(error_summary) <= 500)
  ),
  CONSTRAINT integration_sync_attempts_reference_check CHECK (
    (provider_attempt_reference IS NULL OR pg_catalog.char_length(provider_attempt_reference) <= 512)
    AND (provider_row_locator IS NULL OR pg_catalog.char_length(provider_row_locator) <= 512)
  )
);

CREATE INDEX integration_sync_attempts_task_time_idx
  ON public.integration_sync_attempts (integration_sync_task_id, created_at DESC);
CREATE INDEX integration_sync_attempts_outcome_time_idx
  ON public.integration_sync_attempts (provider_outcome, created_at DESC);
CREATE INDEX integration_sync_attempts_reference_idx
  ON public.integration_sync_attempts (provider_attempt_reference)
  WHERE provider_attempt_reference IS NOT NULL;

CREATE TABLE public.integration_sync_reconciliations (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  reconciliation_idempotency_key text NOT NULL,
  integration_sync_task_id uuid NOT NULL,
  integration_sync_attempt_id uuid NOT NULL,
  evidence_task_id uuid NOT NULL,
  evidence_attempt_id uuid NOT NULL,
  evidence_destination_id uuid NOT NULL,
  evidence_spreadsheet_id text NOT NULL,
  evidence_sheet_gid bigint NOT NULL,
  evidence_snapshot_hash text NOT NULL,
  evidence_destination_snapshot_hash text NOT NULL,
  observed_at timestamptz NOT NULL,
  matched_row_count integer NOT NULL,
  duplicate_row_count integer NOT NULL,
  outcome text NOT NULL,
  evidence_type text NOT NULL,
  evidence_summary text NOT NULL,
  provider_operation_reference text,
  admin_profile_id uuid NOT NULL,
  previous_status text,
  resulting_status text NOT NULL,
  previous_reconciliation_required boolean NOT NULL,
  resulting_reconciliation_required boolean NOT NULL,
  resulting_active_sync boolean NOT NULL,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CONSTRAINT integration_sync_reconciliations_pkey PRIMARY KEY (id),
  CONSTRAINT integration_sync_reconciliations_idempotency_key_check CHECK (
    pg_catalog.btrim(reconciliation_idempotency_key) <> ''
    AND pg_catalog.char_length(reconciliation_idempotency_key) <= 256
  ),
  CONSTRAINT integration_sync_reconciliations_task_fkey
    FOREIGN KEY (integration_sync_task_id) REFERENCES public.integration_sync_tasks(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_reconciliations_attempt_fkey
    FOREIGN KEY (integration_sync_attempt_id, integration_sync_task_id)
    REFERENCES public.integration_sync_attempts(id, integration_sync_task_id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_reconciliations_admin_fkey
    FOREIGN KEY (admin_profile_id) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT integration_sync_reconciliations_outcome_check
    CHECK (outcome IN ('confirmed_applied','confirmed_not_applied','unresolved')),
  CONSTRAINT integration_sync_reconciliations_evidence_type_check CHECK (
    evidence_type IN ('single_row_snapshot_match','provider_operation_reference',
      'provider_negative_confirmation','provider_adapter_guarantee','insufficient_evidence')
  ),
  CONSTRAINT integration_sync_reconciliations_identity_check CHECK (
    evidence_task_id = integration_sync_task_id
    AND evidence_attempt_id = integration_sync_attempt_id
    AND evidence_sheet_gid >= 0
    AND matched_row_count >= 0
    AND duplicate_row_count >= 0
    AND pg_catalog.btrim(evidence_summary) <> ''
    AND pg_catalog.char_length(evidence_summary) <= 2048
    AND (provider_operation_reference IS NULL OR pg_catalog.char_length(provider_operation_reference) <= 512)
  )
);

CREATE UNIQUE INDEX integration_sync_reconciliations_idempotency_uq
  ON public.integration_sync_reconciliations (integration_sync_task_id, reconciliation_idempotency_key);

CREATE INDEX integration_sync_reconciliations_task_time_idx
  ON public.integration_sync_reconciliations (integration_sync_task_id, created_at DESC);
CREATE INDEX integration_sync_reconciliations_attempt_time_idx
  ON public.integration_sync_reconciliations (integration_sync_attempt_id, created_at DESC);
CREATE INDEX integration_sync_reconciliations_outcome_time_idx
  ON public.integration_sync_reconciliations (outcome, created_at DESC);
CREATE INDEX integration_sync_reconciliations_admin_time_idx
  ON public.integration_sync_reconciliations (admin_profile_id, created_at DESC);

ALTER TABLE public.integration_sync_tasks
  ADD CONSTRAINT integration_sync_tasks_last_reconciliation_fkey
  FOREIGN KEY (last_reconciliation_id)
  REFERENCES public.integration_sync_reconciliations(id) ON DELETE RESTRICT;

CREATE OR REPLACE FUNCTION public.integration_sync_set_updated_at()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  NEW.updated_at := pg_catalog.clock_timestamp();
  RETURN NEW;
END;
$function$;

CREATE TRIGGER integration_destinations_set_updated_at
  BEFORE UPDATE ON public.integration_destinations FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_set_updated_at();
CREATE TRIGGER integration_sync_tasks_set_updated_at
  BEFORE UPDATE ON public.integration_sync_tasks FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_set_updated_at();

CREATE OR REPLACE FUNCTION public.integration_sync_prevent_snapshot_change()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  IF OLD.request_state = 'approved' THEN
    IF NEW.destination_id IS DISTINCT FROM OLD.destination_id
       OR NEW.integration_key IS DISTINCT FROM OLD.integration_key
       OR NEW.application_id IS DISTINCT FROM OLD.application_id
       OR NEW.approved_operation_idempotency_key IS DISTINCT FROM OLD.approved_operation_idempotency_key
       OR NEW.approved_payload IS DISTINCT FROM OLD.approved_payload
       OR NEW.approved_payload_version IS DISTINCT FROM OLD.approved_payload_version
       OR NEW.approved_payload_hash IS DISTINCT FROM OLD.approved_payload_hash
       OR NEW.approved_payload_jcs IS DISTINCT FROM OLD.approved_payload_jcs
       OR NEW.approved_assessment_id IS DISTINCT FROM OLD.approved_assessment_id
       OR NEW.approved_override_id IS DISTINCT FROM OLD.approved_override_id
       OR NEW.approved_destination_snapshot IS DISTINCT FROM OLD.approved_destination_snapshot
       OR NEW.approved_destination_snapshot_version IS DISTINCT FROM OLD.approved_destination_snapshot_version
       OR NEW.approved_destination_snapshot_hash IS DISTINCT FROM OLD.approved_destination_snapshot_hash
       OR NEW.approved_destination_snapshot_jcs IS DISTINCT FROM OLD.approved_destination_snapshot_jcs THEN
      RAISE EXCEPTION 'Approved integration snapshots and identity are immutable' USING ERRCODE = '55000';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.integration_destination_guard_reference()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  IF OLD.id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.integration_sync_tasks t WHERE t.destination_id = OLD.id
  ) AND (
    NEW.agency_settings_id IS DISTINCT FROM OLD.agency_settings_id
    OR NEW.integration_key IS DISTINCT FROM OLD.integration_key
    OR NEW.provider IS DISTINCT FROM OLD.provider
    OR NEW.destination_key IS DISTINCT FROM OLD.destination_key
    OR NEW.google_account_ref IS DISTINCT FROM OLD.google_account_ref
    OR NEW.spreadsheet_id IS DISTINCT FROM OLD.spreadsheet_id
      OR NEW.sheet_gid IS DISTINCT FROM OLD.sheet_gid
      OR NEW.destination_schema_version IS DISTINCT FROM OLD.destination_schema_version
      OR NEW.header_mapping IS DISTINCT FROM OLD.header_mapping
      OR NEW.column_positions IS DISTINCT FROM OLD.column_positions
      OR NEW.write_range IS DISTINCT FROM OLD.write_range
      OR NEW.write_mode IS DISTINCT FROM OLD.write_mode
  ) THEN
    RAISE EXCEPTION 'Referenced destination identity cannot be changed' USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_integration_destination(
  p_admin_profile_id uuid, p_agency_settings_id uuid, p_integration_key text,
  p_destination_key text, p_display_name text, p_google_account_ref text,
  p_spreadsheet_id text, p_sheet_gid bigint, p_sheet_title text,
  p_destination_schema_version text, p_header_mapping jsonb,
  p_column_positions jsonb, p_write_range text, p_write_mode text
)
RETURNS public.integration_destinations
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_destination public.integration_destinations%ROWTYPE; v_column text; v_positions integer[] := ARRAY[]::integer[];
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  IF NOT EXISTS (SELECT 1 FROM public.agency_settings WHERE id=p_agency_settings_id AND singleton_key='agency') THEN RAISE EXCEPTION 'Agency settings row does not exist' USING ERRCODE='23503'; END IF;
  IF p_destination_schema_version IS NULL OR pg_catalog.btrim(p_destination_schema_version)=''
     OR p_header_mapping IS NULL OR pg_catalog.jsonb_typeof(p_header_mapping)<>'object'
     OR p_column_positions IS NULL OR pg_catalog.jsonb_typeof(p_column_positions)<>'object'
     OR p_write_range IS NULL OR pg_catalog.btrim(p_write_range)=''
     OR p_write_mode NOT IN ('upsert_by_application_id','append_deduplicated') THEN
    RAISE EXCEPTION 'Destination schema, mapping, range and write mode are invalid' USING ERRCODE='22023';
  END IF;
  FOREACH v_column IN ARRAY ARRAY['name','years_of_experience','software','sector','score','strength','gaps','recommendation','email','date_added','application_id'] LOOP
    IF NOT (p_header_mapping ? v_column) OR pg_catalog.jsonb_typeof(p_header_mapping->v_column) <> 'string' OR pg_catalog.btrim(p_header_mapping->>v_column)='' OR NOT (p_column_positions ? v_column) OR pg_catalog.jsonb_typeof(p_column_positions->v_column) <> 'number' OR (p_column_positions->>v_column)::numeric <> pg_catalog.trunc((p_column_positions->>v_column)::numeric) OR (p_column_positions->>v_column)::numeric < 1 OR (p_column_positions->>v_column)::numeric > 1000 THEN
      RAISE EXCEPTION 'Destination mapping is missing or invalid for column: %',v_column USING ERRCODE='22023';
    END IF;
    v_positions := pg_catalog.array_append(v_positions,(p_column_positions->>v_column)::numeric::integer);
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_catalog.unnest(v_positions) AS positions(position) GROUP BY position HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Destination mapping contains duplicate column positions' USING ERRCODE='22023';
  END IF;
  INSERT INTO public.integration_destinations(agency_settings_id,integration_key,destination_key,display_name,google_account_ref,spreadsheet_id,sheet_gid,sheet_title,destination_schema_version,header_mapping,column_positions,write_range,write_mode,created_by)
  VALUES(p_agency_settings_id,pg_catalog.btrim(p_integration_key),pg_catalog.btrim(p_destination_key),pg_catalog.btrim(p_display_name),pg_catalog.btrim(p_google_account_ref),pg_catalog.btrim(p_spreadsheet_id),p_sheet_gid,pg_catalog.btrim(p_sheet_title),pg_catalog.btrim(p_destination_schema_version),p_header_mapping,p_column_positions,pg_catalog.btrim(p_write_range),p_write_mode,p_admin_profile_id)
  RETURNING * INTO v_destination;
  RETURN v_destination;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_integration_destination(
  p_admin_profile_id uuid, p_destination_id uuid, p_display_name text, p_sheet_title text
)
RETURNS public.integration_destinations
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_destination public.integration_destinations%ROWTYPE;
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  UPDATE public.integration_destinations SET display_name=pg_catalog.btrim(p_display_name),sheet_title=pg_catalog.btrim(p_sheet_title)
   WHERE id=p_destination_id RETURNING * INTO v_destination;
  IF NOT FOUND THEN RAISE EXCEPTION 'Destination does not exist' USING ERRCODE='23503'; END IF;
  RETURN v_destination;
END;
$function$;

CREATE OR REPLACE FUNCTION public.deactivate_integration_destination(p_admin_profile_id uuid, p_destination_id uuid)
RETURNS public.integration_destinations
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_destination public.integration_destinations%ROWTYPE;
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  UPDATE public.integration_destinations SET is_active=false WHERE id=p_destination_id RETURNING * INTO v_destination;
  IF NOT FOUND THEN RAISE EXCEPTION 'Destination does not exist' USING ERRCODE='23503'; END IF;
  RETURN v_destination;
END;
$function$;

CREATE TRIGGER integration_sync_tasks_snapshot_guard
  BEFORE UPDATE ON public.integration_sync_tasks FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_prevent_snapshot_change();
CREATE TRIGGER integration_destinations_reference_guard
  BEFORE UPDATE ON public.integration_destinations FOR EACH ROW
  EXECUTE FUNCTION public.integration_destination_guard_reference();

CREATE OR REPLACE FUNCTION public.integration_sync_prevent_history_change()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  RAISE EXCEPTION 'Integration history is append-only: %', OLD.id USING ERRCODE = '55000';
END;
$function$;

CREATE TRIGGER integration_sync_attempts_prevent_update
  BEFORE UPDATE ON public.integration_sync_attempts FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_prevent_history_change();
CREATE TRIGGER integration_sync_attempts_prevent_delete
  BEFORE DELETE ON public.integration_sync_attempts FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_prevent_history_change();
CREATE TRIGGER integration_sync_reconciliations_prevent_update
  BEFORE UPDATE ON public.integration_sync_reconciliations FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_prevent_history_change();
CREATE TRIGGER integration_sync_reconciliations_prevent_delete
  BEFORE DELETE ON public.integration_sync_reconciliations FOR EACH ROW
  EXECUTE FUNCTION public.integration_sync_prevent_history_change();

CREATE OR REPLACE FUNCTION public.integration_sync_validate_payload(p_payload jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = '' AS $function$
DECLARE v_key text; v_required text[] := ARRAY['name','years_of_experience','software','sector','score','strength','gaps','recommendation','email','date_added','application_id'];
BEGIN
  IF p_payload IS NULL OR pg_catalog.jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'Approved payload must be a JSON object' USING ERRCODE = '22023';
  END IF;
  FOR v_key IN SELECT pg_catalog.jsonb_object_keys(p_payload) LOOP
    IF v_key NOT IN ('name','years_of_experience','software','sector','score',
      'strength','gaps','recommendation','email','date_added','application_id') THEN
      RAISE EXCEPTION 'Approved payload contains an unexpected key: %', v_key USING ERRCODE = '22023';
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM pg_catalog.jsonb_object_keys(p_payload)) <> cardinality(v_required) THEN
    RAISE EXCEPTION 'Approved payload must contain the complete allowlisted snapshot' USING ERRCODE='22023';
  END IF;
  FOREACH v_key IN ARRAY v_required LOOP
    IF NOT (p_payload ? v_key) THEN RAISE EXCEPTION 'Approved payload is missing key: %',v_key USING ERRCODE='22023'; END IF;
  END LOOP;
  IF NOT (p_payload ? 'application_id')
     OR pg_catalog.jsonb_typeof(p_payload->'application_id') <> 'string' THEN
    RAISE EXCEPTION 'Approved payload must contain hidden application_id' USING ERRCODE = '22023';
  END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'name') <> 'string' OR pg_catalog.btrim(p_payload->>'name') = '' OR pg_catalog.char_length(p_payload->>'name') > 256 THEN RAISE EXCEPTION 'Payload name is invalid' USING ERRCODE='22023'; END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'years_of_experience') NOT IN ('null','number')
     OR (pg_catalog.jsonb_typeof(p_payload->'years_of_experience') = 'number'
       AND ((p_payload->>'years_of_experience')::numeric < 0 OR (p_payload->>'years_of_experience')::numeric > 100)) THEN
    RAISE EXCEPTION 'Payload years_of_experience is invalid' USING ERRCODE='22023';
  END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'score') <> 'string'
     OR (p_payload->>'score') !~ '^(100\.00|[0-9]{1,2}\.[0-9]{2})$'
     OR (p_payload->>'score')::numeric < 0 OR (p_payload->>'score')::numeric > 100 THEN
    RAISE EXCEPTION 'Payload score is invalid' USING ERRCODE='22023';
  END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'recommendation') <> 'string' OR (p_payload->>'recommendation') NOT IN ('shortlist','maybe','review_for_rejection') THEN RAISE EXCEPTION 'Payload recommendation is invalid' USING ERRCODE='22023'; END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'email') <> 'string' OR pg_catalog.btrim(p_payload->>'email') = '' OR pg_catalog.char_length(p_payload->>'email') > 320 OR (p_payload->>'email') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN RAISE EXCEPTION 'Payload email is invalid' USING ERRCODE='22023'; END IF;
  IF pg_catalog.jsonb_typeof(p_payload->'date_added') <> 'string' OR pg_catalog.btrim(p_payload->>'date_added') = '' OR pg_catalog.char_length(p_payload->>'date_added') > 64 THEN RAISE EXCEPTION 'Payload date_added is invalid' USING ERRCODE='22023'; END IF;
  IF (p_payload->>'application_id') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN RAISE EXCEPTION 'Payload application_id is invalid' USING ERRCODE='22023'; END IF;
  FOREACH v_key IN ARRAY ARRAY['software','sector'] LOOP
    IF pg_catalog.jsonb_typeof(p_payload->v_key) NOT IN ('null','string')
       OR (pg_catalog.jsonb_typeof(p_payload->v_key) = 'string' AND pg_catalog.char_length(p_payload->>v_key) > 4096) THEN
      RAISE EXCEPTION 'Payload text field is invalid: %',v_key USING ERRCODE='22023';
    END IF;
  END LOOP;
  FOREACH v_key IN ARRAY ARRAY['strength','gaps'] LOOP
    IF pg_catalog.jsonb_typeof(p_payload->v_key) <> 'array'
       OR EXISTS (
         SELECT 1 FROM pg_catalog.jsonb_array_elements(p_payload->v_key) AS item
         WHERE pg_catalog.jsonb_typeof(item) <> 'string'
            OR pg_catalog.char_length(item #>> '{}') > 4096
       ) THEN
      RAISE EXCEPTION 'Payload list field is invalid: %',v_key USING ERRCODE='22023';
    END IF;
  END LOOP;
  IF p_payload ? 'cv' OR p_payload ? 'cv_text' OR p_payload ? 'extracted_text'
     OR p_payload ? 'raw_output' OR p_payload ? 'credentials' OR p_payload ? 'token' THEN
    RAISE EXCEPTION 'Approved payload contains prohibited sensitive data' USING ERRCODE = '22023';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.integration_sync_jcs_sha256(p_canonical_jcs text)
RETURNS text LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  IF p_canonical_jcs IS NULL OR pg_catalog.btrim(p_canonical_jcs) = ''
     OR pg_catalog.char_length(p_canonical_jcs) > 65536
      OR p_canonical_jcs ~ E'[\\x00-\\x08\\x0B\\x0C\\x0E-\\x1F]' THEN
    RAISE EXCEPTION 'Canonical JCS representation is invalid or unavailable' USING ERRCODE = '22023';
  END IF;
  PERFORM p_canonical_jcs::jsonb;
  RETURN pg_catalog.encode(public.digest(pg_catalog.convert_to(p_canonical_jcs, 'UTF8'), 'sha256'), 'hex');
EXCEPTION WHEN invalid_text_representation THEN
  RAISE EXCEPTION 'Canonical JCS representation is not valid JSON' USING ERRCODE = '22023';
END;
$function$;

CREATE OR REPLACE FUNCTION public.integration_sync_approved_operation_key(
  p_integration_key text, p_destination_id uuid, p_application_id uuid,
  p_payload_hash text, p_destination_snapshot_hash text
)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $function$
DECLARE v_tuple text;
BEGIN
  v_tuple := 'v1|' || pg_catalog.char_length(p_integration_key) || ':' || p_integration_key
    || '|' || p_destination_id::text || '|' || p_application_id::text
    || '|' || p_payload_hash || '|' || p_destination_snapshot_hash;
  RETURN 'v1:' || pg_catalog.encode(public.digest(pg_catalog.convert_to(v_tuple,'UTF8'),'sha256'),'hex');
END;
$function$;

CREATE OR REPLACE FUNCTION public.integration_sync_require_admin(p_profile_id uuid)
RETURNS void LANGUAGE plpgsql SET search_path = '' AS $function$
BEGIN
  IF p_profile_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = p_profile_id AND p.role = 'admin' AND p.is_active
  ) THEN
    RAISE EXCEPTION 'Active Admin profile is required' USING ERRCODE = '42501';
  END IF;
END;
$function$;

-- The application server cannot read these source tables directly because
-- Migration 0006 and this migration revoke table access from service_role.
-- This narrow read RPC exposes only the fields needed to construct the
-- approved snapshots. approve_integration_sync() re-reads and validates the
-- same records under its task/source locks before committing approval.
CREATE OR REPLACE FUNCTION public.read_integration_sync_approval_source(
  p_task_id uuid, p_admin_profile_id uuid
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_task public.integration_sync_tasks%ROWTYPE;
  v_application public.applications%ROWTYPE;
  v_candidate public.candidates%ROWTYPE;
  v_assessment public.assessments%ROWTYPE;
  v_override public.assessment_overrides%ROWTYPE;
  v_destination public.integration_destinations%ROWTYPE;
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  IF p_task_id IS NULL THEN
    RAISE EXCEPTION 'Integration task is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_task
    FROM public.integration_sync_tasks
   WHERE id = p_task_id AND request_state = 'pending'
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Only pending integration tasks can be prepared for approval' USING ERRCODE = '55000';
  END IF;

  SELECT * INTO v_application
    FROM public.applications
   WHERE id = v_task.application_id
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', v_task.application_id USING ERRCODE = '23503';
  END IF;

  SELECT * INTO v_candidate
    FROM public.candidates
   WHERE id = v_application.candidate_id
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Candidate does not exist for application: %', v_task.application_id USING ERRCODE = '23503';
  END IF;

  SELECT * INTO v_assessment
    FROM public.assessments
   WHERE application_id = v_task.application_id AND status = 'completed'
   ORDER BY assessment_number DESC, completed_at DESC, id DESC
   LIMIT 1
   FOR SHARE;
  IF NOT FOUND OR v_assessment.calculated_overall_score IS NULL THEN
    RAISE EXCEPTION 'A completed assessment with a calculated score is required' USING ERRCODE = '55000';
  END IF;

  SELECT * INTO v_override
    FROM public.assessment_overrides
   WHERE assessment_id = v_assessment.id AND application_id = v_task.application_id
   ORDER BY created_at DESC, id DESC
   LIMIT 1
   FOR SHARE;

  SELECT * INTO v_destination
    FROM public.integration_destinations
   WHERE id = v_task.destination_id
     AND is_active
     AND agency_settings_id IN (SELECT id FROM public.agency_settings WHERE singleton_key = 'agency')
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active destination does not belong to this agency' USING ERRCODE = '23503';
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'application', pg_catalog.jsonb_build_object(
      'id', v_application.id,
      'created_at', pg_catalog.to_char(v_application.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'candidate', pg_catalog.jsonb_build_object(
        'first_name', v_candidate.first_name,
        'last_name', v_candidate.last_name,
        'email', v_candidate.email
      )
    ),
    'assessment', pg_catalog.jsonb_build_object(
      'id', v_assessment.id,
      'calculated_overall_score', v_assessment.calculated_overall_score,
      'strengths', v_assessment.strengths,
      'gaps', v_assessment.gaps,
      'ai_recommendation', v_assessment.ai_recommendation
    ),
    'override', CASE WHEN v_override.id IS NULL THEN NULL ELSE pg_catalog.jsonb_build_object(
      'id', v_override.id,
      'decision', v_override.decision
    ) END,
    'destination', pg_catalog.jsonb_build_object(
      'provider', v_destination.provider,
      'integration_key', v_destination.integration_key,
      'id', v_destination.id,
      'agency_settings_id', v_destination.agency_settings_id,
      'google_account_ref', v_destination.google_account_ref,
      'spreadsheet_id', v_destination.spreadsheet_id,
      'sheet_gid', v_destination.sheet_gid,
      'sheet_title', v_destination.sheet_title,
      'destination_schema_version', v_destination.destination_schema_version,
      'header_mapping', v_destination.header_mapping,
      'column_positions', v_destination.column_positions,
      'write_range', v_destination.write_range,
      'write_mode', v_destination.write_mode
    )
  );
END;
$function$;

-- Migration 0007 deliberately keeps its generic helper limited to recruitment
-- actions and application entities. Migration 0009 extends only the table
-- action check and uses this narrowly scoped helper for integration entities.
-- The existing actor-shape table constraint and append-only triggers remain in
-- force; this helper does not grant direct activity_logs access.
ALTER TABLE public.activity_logs DROP CONSTRAINT activity_logs_action_check;
ALTER TABLE public.activity_logs ADD CONSTRAINT activity_logs_action_check CHECK (
  action IN (
    'application_created', 'application_status_changed',
    'application_assigned', 'application_unassigned',
    'application_system_assigned', 'application_system_unassigned',
    'integration_sync_requested', 'integration_sync_approved',
    'integration_sync_rejected', 'integration_sync_claimed',
    'integration_sync_retried', 'integration_sync_permanently_failed',
    'integration_sync_attempt_prepared', 'integration_sync_attempt_started',
    'integration_sync_attempt_confirmed_success',
    'integration_sync_attempt_confirmed_failure',
    'integration_sync_attempt_uncertain', 'integration_sync_lease_recovered',
    'integration_sync_reconciliation_submitted',
    'integration_sync_reconciliation_confirmed_applied',
    'integration_sync_reconciliation_confirmed_not_applied',
    'integration_sync_reconciliation_unresolved'
  )
);

CREATE OR REPLACE FUNCTION public.integration_sync_audit_insert(
  p_actor_profile_id uuid,
  p_actor_type text,
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_metadata jsonb
)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_id uuid;
  v_key text;
  v_allowed text[] := ARRAY[
    'task_id','attempt_id','reconciliation_id','previous_status',
    'resulting_status','provider_outcome','reconciliation_outcome',
    'error_code','attempt_number','worker_id'
  ];
  v_action_entity text;
BEGIN
  IF p_actor_type NOT IN ('user','system') THEN
    RAISE EXCEPTION 'Integration audit actor type is invalid' USING ERRCODE = '42501';
  END IF;
  IF p_actor_type = 'user' THEN
    IF p_actor_profile_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.profiles p
       WHERE p.id = p_actor_profile_id AND p.is_active
    ) THEN
      RAISE EXCEPTION 'Integration audit user actor must be active' USING ERRCODE = '42501';
    END IF;
  ELSIF p_actor_profile_id IS NOT NULL THEN
    RAISE EXCEPTION 'Integration audit system actor cannot have a profile' USING ERRCODE = '22023';
  END IF;

  IF p_action NOT IN (
    'integration_sync_requested','integration_sync_approved',
    'integration_sync_rejected','integration_sync_claimed',
    'integration_sync_retried','integration_sync_permanently_failed',
    'integration_sync_attempt_prepared','integration_sync_attempt_started',
    'integration_sync_attempt_confirmed_success',
    'integration_sync_attempt_confirmed_failure',
    'integration_sync_attempt_uncertain','integration_sync_lease_recovered',
    'integration_sync_reconciliation_submitted',
    'integration_sync_reconciliation_confirmed_applied',
    'integration_sync_reconciliation_confirmed_not_applied',
    'integration_sync_reconciliation_unresolved'
  ) THEN
    RAISE EXCEPTION 'Unsupported integration audit action: %', p_action USING ERRCODE = '22023';
  END IF;
  IF p_entity_type NOT IN ('integration_sync_task','integration_sync_attempt','integration_sync_reconciliation')
     OR p_entity_id IS NULL OR p_metadata IS NULL
     OR pg_catalog.jsonb_typeof(p_metadata) <> 'object' THEN
    RAISE EXCEPTION 'Integration audit entity or metadata is invalid' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.jsonb_object_keys(p_metadata) k(key)
     WHERE k.key <> ALL (v_allowed)
  ) OR (SELECT count(*) FROM pg_catalog.jsonb_object_keys(p_metadata)) <> cardinality(v_allowed) THEN
    RAISE EXCEPTION 'Integration audit metadata schema is invalid' USING ERRCODE = '22023';
  END IF;
  FOREACH v_key IN ARRAY v_allowed LOOP
    IF NOT (p_metadata ? v_key) THEN
      RAISE EXCEPTION 'Integration audit metadata is missing key: %', v_key USING ERRCODE = '22023';
    END IF;
  END LOOP;
  IF pg_catalog.jsonb_typeof(p_metadata->'task_id') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'attempt_id') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'reconciliation_id') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'previous_status') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'resulting_status') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'provider_outcome') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'reconciliation_outcome') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'error_code') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'worker_id') NOT IN ('null','string')
     OR pg_catalog.jsonb_typeof(p_metadata->'attempt_number') NOT IN ('null','number') THEN
    RAISE EXCEPTION 'Integration audit metadata value types are invalid' USING ERRCODE='22023';
  END IF;
  IF pg_catalog.char_length(COALESCE(p_metadata->>'worker_id','')) > 128
     OR pg_catalog.char_length(COALESCE(p_metadata->>'error_code','')) > 128
     OR pg_catalog.char_length(COALESCE(p_metadata->>'previous_status','')) > 128
     OR pg_catalog.char_length(COALESCE(p_metadata->>'resulting_status','')) > 128
     OR pg_catalog.char_length(COALESCE(p_metadata->>'provider_outcome','')) > 64
     OR pg_catalog.char_length(COALESCE(p_metadata->>'reconciliation_outcome','')) > 64 THEN
    RAISE EXCEPTION 'Integration audit metadata value is too long' USING ERRCODE = '22023';
  END IF;
  IF p_metadata->>'task_id' IS NOT NULL THEN PERFORM (p_metadata->>'task_id')::uuid; END IF;
  IF p_metadata->>'attempt_id' IS NOT NULL THEN PERFORM (p_metadata->>'attempt_id')::uuid; END IF;
  IF p_metadata->>'reconciliation_id' IS NOT NULL THEN PERFORM (p_metadata->>'reconciliation_id')::uuid; END IF;
  IF p_metadata->>'attempt_number' IS NOT NULL THEN PERFORM (p_metadata->>'attempt_number')::integer; END IF;
  IF p_metadata->>'attempt_number' IS NOT NULL AND ((p_metadata->>'attempt_number')::integer <= 0 OR (p_metadata->>'attempt_number')::integer > 10) THEN RAISE EXCEPTION 'Integration audit attempt number is out of range' USING ERRCODE='22023'; END IF;
  IF COALESCE(p_metadata->>'previous_status','') NOT IN ('','queued','processing','retry_wait','failed','synced')
     OR COALESCE(p_metadata->>'resulting_status','') NOT IN ('','queued','processing','retry_wait','failed','synced')
     OR COALESCE(p_metadata->>'provider_outcome','') NOT IN ('','not_attempted','confirmed_success','confirmed_failure','uncertain')
     OR COALESCE(p_metadata->>'reconciliation_outcome','') NOT IN ('','confirmed_applied','confirmed_not_applied','unresolved') THEN
    RAISE EXCEPTION 'Integration audit status or outcome is invalid' USING ERRCODE='22023';
  END IF;
  IF p_metadata->>'worker_id' IS NOT NULL AND p_metadata->>'worker_id' !~ '^[A-Za-z0-9._:/-]{1,128}$' THEN RAISE EXCEPTION 'Integration audit worker ID is invalid' USING ERRCODE='22023'; END IF;
  IF p_metadata->>'error_code' IS NOT NULL AND p_metadata->>'error_code' !~ '^[A-Za-z0-9._:-]{1,128}$' THEN RAISE EXCEPTION 'Integration audit error code is invalid' USING ERRCODE='22023'; END IF;

  v_action_entity := CASE
    WHEN p_action = 'integration_sync_lease_recovered' THEN p_entity_type
    WHEN p_action IN ('integration_sync_attempt_confirmed_success',
      'integration_sync_attempt_confirmed_failure','integration_sync_attempt_uncertain',
      'integration_sync_lease_recovered')
      THEN 'integration_sync_attempt'
    WHEN p_action LIKE 'integration_sync_reconciliation_%'
      THEN 'integration_sync_reconciliation'
    ELSE 'integration_sync_task'
  END;
  IF p_entity_type <> v_action_entity THEN
    RAISE EXCEPTION 'Integration audit action/entity mismatch' USING ERRCODE = '22023';
  END IF;
  IF p_entity_type = 'integration_sync_task' AND NOT EXISTS (
    SELECT 1 FROM public.integration_sync_tasks WHERE id = p_entity_id
  ) THEN RAISE EXCEPTION 'Integration audit task does not exist' USING ERRCODE = '23503'; END IF;
  IF p_entity_type = 'integration_sync_attempt' AND NOT EXISTS (
    SELECT 1 FROM public.integration_sync_attempts WHERE id = p_entity_id
  ) THEN RAISE EXCEPTION 'Integration audit attempt does not exist' USING ERRCODE = '23503'; END IF;
  IF p_entity_type = 'integration_sync_reconciliation' AND NOT EXISTS (
    SELECT 1 FROM public.integration_sync_reconciliations WHERE id = p_entity_id
  ) THEN RAISE EXCEPTION 'Integration audit reconciliation does not exist' USING ERRCODE = '23503'; END IF;
  IF (p_entity_type = 'integration_sync_task' AND (CASE WHEN p_metadata->>'task_id' IS NULL THEN NULL ELSE (p_metadata->>'task_id')::uuid END) IS DISTINCT FROM p_entity_id)
     OR (p_entity_type = 'integration_sync_attempt' AND (CASE WHEN p_metadata->>'attempt_id' IS NULL THEN NULL ELSE (p_metadata->>'attempt_id')::uuid END) IS DISTINCT FROM p_entity_id)
     OR (p_entity_type = 'integration_sync_reconciliation' AND (CASE WHEN p_metadata->>'reconciliation_id' IS NULL THEN NULL ELSE (p_metadata->>'reconciliation_id')::uuid END) IS DISTINCT FROM p_entity_id) THEN
    RAISE EXCEPTION 'Integration audit metadata identity mismatch' USING ERRCODE = '23514';
  END IF;
  IF p_metadata ? 'token' OR p_metadata ? 'claim_token' OR p_metadata ? 'credential'
     OR p_metadata ? 'secret' OR p_metadata ? 'cv_text' OR p_metadata ? 'raw_output' THEN
    RAISE EXCEPTION 'Integration audit metadata contains prohibited data' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.activity_logs(actor_profile_id,actor_type,action,entity_type,entity_id,summary,metadata)
  VALUES (p_actor_profile_id,p_actor_type,p_action,p_entity_type,p_entity_id,p_action,p_metadata)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.request_integration_sync(
  p_destination_id uuid, p_application_id uuid, p_request_idempotency_key text,
  p_requested_by uuid DEFAULT NULL, p_request_purpose text DEFAULT 'google_sheets_sync'
)
RETURNS public.integration_sync_tasks
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
  DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_key text; v_purpose text; v_integration_key text;
BEGIN
  v_key := pg_catalog.btrim(p_request_idempotency_key);
  v_purpose := pg_catalog.btrim(p_request_purpose);
  IF p_destination_id IS NULL OR p_application_id IS NULL OR v_key = '' OR pg_catalog.char_length(v_key) > 256 OR v_purpose = '' OR pg_catalog.char_length(v_purpose) > 128 THEN
    RAISE EXCEPTION 'Integration request fields are invalid' USING ERRCODE = '22023';
  END IF;
  IF p_requested_by IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles p
     WHERE p.id = p_requested_by AND p.is_active AND p.role IN ('admin','recruiter')
  ) THEN
    RAISE EXCEPTION 'Requester must be an active recruiter or admin' USING ERRCODE='42501';
  END IF;
   SELECT d.integration_key INTO v_integration_key
    FROM public.integration_destinations d
    WHERE d.id = p_destination_id
      AND d.agency_settings_id IN (SELECT id FROM public.agency_settings WHERE singleton_key = 'agency');
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE request_idempotency_key = v_key FOR UPDATE;
  IF FOUND THEN
    IF v_task.integration_key IS DISTINCT FROM v_integration_key
       OR v_task.destination_id IS DISTINCT FROM p_destination_id
       OR v_task.application_id IS DISTINCT FROM p_application_id
       OR v_task.request_purpose IS DISTINCT FROM v_purpose
       OR v_task.requested_by IS DISTINCT FROM p_requested_by THEN
      RAISE EXCEPTION 'Request idempotency key is being reused for a different operation' USING ERRCODE='23505';
    END IF;
    RETURN v_task;
  END IF;
  INSERT INTO public.integration_sync_tasks (destination_id, integration_key, application_id, request_idempotency_key, request_purpose, requested_by)
  SELECT d.id, d.integration_key, p_application_id, v_key, v_purpose, p_requested_by
  FROM public.integration_destinations d
   WHERE d.id = p_destination_id AND d.is_active
     AND d.agency_settings_id IN (SELECT id FROM public.agency_settings WHERE singleton_key = 'agency')
  RETURNING * INTO v_task;
  IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.applications a WHERE a.id = p_application_id) THEN
    RAISE EXCEPTION 'Active destination or application does not exist' USING ERRCODE = '23503';
  END IF;
  PERFORM public.integration_sync_audit_insert(
    p_requested_by,
    'user',
    'integration_sync_requested','integration_sync_task',v_task.id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',NULL,'reconciliation_id',NULL,
      'previous_status',NULL,'resulting_status',NULL,'provider_outcome',NULL,
      'reconciliation_outcome',NULL,'error_code',NULL,'attempt_number',NULL,'worker_id',NULL)
  );
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_integration_sync(
  p_task_id uuid, p_admin_profile_id uuid, p_approved_payload jsonb,
  p_payload_jcs text, p_payload_version text, p_destination_jcs text,
  p_destination_snapshot_version text
)
RETURNS public.integration_sync_tasks
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
  DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_dest public.integration_destinations%ROWTYPE; v_destination_snapshot jsonb;
  v_application public.applications%ROWTYPE; v_candidate public.candidates%ROWTYPE;
  v_assessment public.assessments%ROWTYPE;
  v_override public.assessment_overrides%ROWTYPE; v_expected_payload jsonb;
  v_existing public.integration_sync_tasks%ROWTYPE; v_payload_hash text; v_destination_hash text; v_key text;
BEGIN
  -- This privileged RPC is callable only by the trusted application-server
  -- path. That server must derive p_admin_profile_id from its verified
  -- recruiter/admin session, read the authoritative records used below, and
  -- produce RFC 8785 JCS with NFC normalization before calling this RPC.
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  PERFORM public.integration_sync_validate_payload(p_approved_payload);
  IF p_task_id IS NULL OR p_payload_version IS NULL OR p_destination_snapshot_version IS NULL THEN RAISE EXCEPTION 'Approval fields are invalid' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.request_state <> 'pending' THEN
    RAISE EXCEPTION 'Only pending integration tasks can be approved' USING ERRCODE = '55000';
  END IF;
  SELECT * INTO v_application
    FROM public.applications
   WHERE id = v_task.application_id
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', v_task.application_id USING ERRCODE = '23503';
  END IF;
  SELECT * INTO v_candidate
    FROM public.candidates
   WHERE id = v_application.candidate_id
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Candidate does not exist for application: %', v_task.application_id USING ERRCODE = '23503';
  END IF;
  -- Migration 0006 has no separate selected-assessment pointer. The latest
  -- completed assessment is therefore the selected immutable result for this
  -- task; its latest append-only override, when present, supplies the decision.
  SELECT * INTO v_assessment
    FROM public.assessments
   WHERE application_id = v_task.application_id AND status = 'completed'
   ORDER BY assessment_number DESC, completed_at DESC, id DESC
   LIMIT 1
   FOR SHARE;
  IF NOT FOUND OR v_assessment.calculated_overall_score IS NULL THEN
    RAISE EXCEPTION 'A completed assessment with a calculated score is required' USING ERRCODE = '55000';
  END IF;
  SELECT * INTO v_override
    FROM public.assessment_overrides
   WHERE assessment_id = v_assessment.id AND application_id = v_task.application_id
   ORDER BY created_at DESC, id DESC
   LIMIT 1
   FOR SHARE;
  -- The application server must use this same UTC RFC3339 microsecond form
  -- for date_added before producing the JCS payload.
  v_expected_payload := pg_catalog.jsonb_build_object(
    'name', pg_catalog.concat_ws(' ', v_candidate.first_name, v_candidate.last_name),
    'years_of_experience', NULL,
    'software', NULL,
    'sector', NULL,
    'score', pg_catalog.to_char(v_assessment.calculated_overall_score, 'FM990.00'),
    'strength', v_assessment.strengths,
    'gaps', v_assessment.gaps,
    'recommendation', COALESCE(v_override.decision, v_assessment.ai_recommendation),
    'email', v_candidate.email,
    'date_added', pg_catalog.to_char(v_application.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'application_id', v_application.id
  );
  IF p_approved_payload IS DISTINCT FROM v_expected_payload THEN
    RAISE EXCEPTION 'Approved payload does not match authoritative application and assessment records' USING ERRCODE = '23514';
  END IF;
  IF (p_approved_payload->>'application_id')::uuid <> v_task.application_id THEN
    RAISE EXCEPTION 'Payload application identity does not match task' USING ERRCODE = '23514';
  END IF;
   SELECT * INTO v_dest
     FROM public.integration_destinations
    WHERE id = v_task.destination_id
      AND agency_settings_id IN (SELECT id FROM public.agency_settings WHERE singleton_key = 'agency')
    FOR SHARE;
  IF NOT FOUND OR NOT v_dest.is_active THEN RAISE EXCEPTION 'Destination is unavailable' USING ERRCODE = '23503'; END IF;
  v_destination_snapshot := pg_catalog.jsonb_build_object('provider',v_dest.provider,'integration_key',v_dest.integration_key,'destination_id',v_dest.id,'agency_settings_id',v_dest.agency_settings_id,'google_account_ref',v_dest.google_account_ref,'spreadsheet_id',v_dest.spreadsheet_id,'sheet_gid',v_dest.sheet_gid,'sheet_title',v_dest.sheet_title,'destination_schema_version',v_dest.destination_schema_version,'header_mapping',v_dest.header_mapping,'column_positions',v_dest.column_positions,'write_range',v_dest.write_range,'write_mode',v_dest.write_mode);
  IF p_payload_jcs::jsonb IS DISTINCT FROM p_approved_payload OR p_destination_jcs::jsonb IS DISTINCT FROM v_destination_snapshot THEN
    RAISE EXCEPTION 'Canonical representations do not match approved snapshots' USING ERRCODE = '23514';
  END IF;
  v_payload_hash := public.integration_sync_jcs_sha256(p_payload_jcs);
  v_destination_hash := public.integration_sync_jcs_sha256(p_destination_jcs);
  v_key := public.integration_sync_approved_operation_key(v_task.integration_key,v_task.destination_id,v_task.application_id,v_payload_hash,v_destination_hash);
  SELECT * INTO v_existing FROM public.integration_sync_tasks x
   WHERE x.approved_operation_idempotency_key = v_key AND x.id <> v_task.id FOR UPDATE;
  IF FOUND THEN
    IF v_existing.integration_key IS DISTINCT FROM v_task.integration_key
       OR v_existing.destination_id IS DISTINCT FROM v_task.destination_id
       OR v_existing.application_id IS DISTINCT FROM v_task.application_id
       OR v_existing.approved_payload_hash IS DISTINCT FROM v_payload_hash
       OR v_existing.approved_destination_snapshot_hash IS DISTINCT FROM v_destination_hash
       OR v_existing.approved_payload IS DISTINCT FROM p_approved_payload
       OR v_existing.approved_assessment_id IS DISTINCT FROM v_assessment.id
       OR v_existing.approved_override_id IS DISTINCT FROM v_override.id
       OR v_existing.approved_destination_snapshot IS DISTINCT FROM v_destination_snapshot THEN
      RAISE EXCEPTION 'Approved-operation key collision has different identity or snapshots' USING ERRCODE = '40001';
    END IF;
    -- Idempotent approval: return the canonical approved operation. The
    -- pending duplicate is left unchanged; it is neither mutated nor falsely
    -- marked rejected by this retry.
    RETURN v_existing;
  END IF;
  UPDATE public.integration_sync_tasks SET request_state='approved', operational_status='queued', active_sync=true,
    approved_by=p_admin_profile_id, approved_at=pg_catalog.clock_timestamp(), approved_operation_idempotency_key=v_key,
    approved_payload=p_approved_payload, approved_payload_version=p_payload_version, approved_payload_hash=v_payload_hash, approved_payload_jcs=p_payload_jcs,
    approved_assessment_id=v_assessment.id, approved_override_id=CASE WHEN v_override.id IS NULL THEN NULL ELSE v_override.id END,
    approved_destination_snapshot=v_destination_snapshot,
    approved_destination_snapshot_version=p_destination_snapshot_version, approved_destination_snapshot_hash=v_destination_hash, approved_destination_snapshot_jcs=p_destination_jcs,
    available_at=pg_catalog.clock_timestamp()
  WHERE id=v_task.id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(
    p_admin_profile_id,'user','integration_sync_approved','integration_sync_task',v_task.id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',NULL,'reconciliation_id',NULL,
      'previous_status','pending','resulting_status','queued','provider_outcome',NULL,
      'reconciliation_outcome',NULL,'error_code',NULL,'attempt_number',NULL,'worker_id',NULL)
  );
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reject_integration_sync(p_task_id uuid, p_admin_profile_id uuid, p_reason text)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE;
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' OR pg_catalog.char_length(p_reason) > 500 THEN RAISE EXCEPTION 'Rejection reason is invalid' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.request_state <> 'pending' THEN RAISE EXCEPTION 'Only pending integration tasks can be rejected' USING ERRCODE='55000'; END IF;
  UPDATE public.integration_sync_tasks SET request_state='rejected', rejected_by=p_admin_profile_id, rejected_at=pg_catalog.clock_timestamp(), rejection_reason=pg_catalog.btrim(p_reason) WHERE id=p_task_id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(
    p_admin_profile_id,'user','integration_sync_rejected','integration_sync_task',v_task.id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',NULL,'reconciliation_id',NULL,
      'previous_status','pending','resulting_status',NULL,'provider_outcome',NULL,
      'reconciliation_outcome',NULL,'error_code',NULL,'attempt_number',NULL,'worker_id',NULL)
  );
  RETURN v_task;
END;
$function$;

-- Worker RPCs are intentionally fenced by task ID, worker identity, token and
-- database-clock lease. Preparation reserves an ID in the task projection;
-- finalized-only history is inserted only by terminalization.
CREATE OR REPLACE FUNCTION public.claim_integration_sync_tasks(p_worker_id text, p_batch_size integer, p_lease_seconds integer)
RETURNS SETOF public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_now timestamptz := pg_catalog.clock_timestamp(); v_worker text := pg_catalog.btrim(p_worker_id); v_task public.integration_sync_tasks%ROWTYPE; v_previous_status text;
BEGIN
  IF p_worker_id IS NULL OR p_batch_size IS NULL OR p_lease_seconds IS NULL OR v_worker = '' OR pg_catalog.char_length(v_worker) > 128 OR p_batch_size NOT BETWEEN 1 AND 100 OR p_lease_seconds NOT BETWEEN 60 AND 900 THEN RAISE EXCEPTION 'Invalid worker claim parameters' USING ERRCODE='22023'; END IF;
  FOR v_task IN
    SELECT t.* FROM public.integration_sync_tasks t
     WHERE t.request_state='approved' AND t.operational_status IN ('queued','retry_wait')
       AND t.available_at <= v_now AND NOT t.reconciliation_required
     ORDER BY t.available_at,t.created_at,t.id LIMIT p_batch_size FOR UPDATE SKIP LOCKED
  LOOP
    v_previous_status := v_task.operational_status;
    UPDATE public.integration_sync_tasks SET operational_status='processing', locked_at=v_now,
      locked_by=v_worker, lease_expires_at=v_now+pg_catalog.make_interval(secs=>p_lease_seconds),
      claim_token=pg_catalog.gen_random_uuid() WHERE id=v_task.id RETURNING * INTO v_task;
    PERFORM public.integration_sync_audit_insert(
      NULL,'system','integration_sync_claimed','integration_sync_task',v_task.id,
      pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',NULL,'reconciliation_id',NULL,
        'previous_status',v_previous_status,'resulting_status','processing',
        'provider_outcome',NULL,'reconciliation_outcome',NULL,'error_code',NULL,
        'attempt_number',NULL,'worker_id',v_worker)
    );
    RETURN NEXT v_task;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.renew_integration_sync_lease(p_task_id uuid,p_worker_id text,p_claim_token uuid,p_lease_seconds integer)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_now timestamptz:=pg_catalog.clock_timestamp();
BEGIN
  IF p_task_id IS NULL OR p_worker_id IS NULL OR p_claim_token IS NULL OR p_lease_seconds IS NULL OR p_worker_id = '' OR pg_catalog.char_length(p_worker_id)>128 OR p_lease_seconds NOT BETWEEN 60 AND 900 THEN RAISE EXCEPTION 'Invalid lease parameters' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.operational_status<>'processing' OR v_task.locked_by<>p_worker_id OR v_task.claim_token<>p_claim_token OR v_task.lease_expires_at<=v_now THEN RAISE EXCEPTION 'Stale integration lease' USING ERRCODE='40001'; END IF;
  UPDATE public.integration_sync_tasks SET lease_expires_at=v_now+pg_catalog.make_interval(secs=>p_lease_seconds) WHERE id=p_task_id RETURNING * INTO v_task; RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prepare_integration_sync_attempt(p_task_id uuid,p_worker_id text,p_claim_token uuid)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_now timestamptz:=pg_catalog.clock_timestamp();
BEGIN
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF p_task_id IS NULL OR p_worker_id IS NULL OR p_claim_token IS NULL OR pg_catalog.char_length(p_worker_id)>128 OR NOT FOUND OR v_task.operational_status<>'processing' OR v_task.locked_by<>p_worker_id OR v_task.claim_token<>p_claim_token OR v_task.lease_expires_at<=v_now OR v_task.reconciliation_required OR v_task.attempt_count>=v_task.max_attempts THEN RAISE EXCEPTION 'Integration task is not eligible for preparation' USING ERRCODE='40001'; END IF;
  IF v_task.current_attempt_id IS NOT NULL AND NOT (
    v_task.current_provider_attempt_phase='completed'
    AND (
      v_task.current_attempt_outcome IN ('not_attempted','confirmed_failure')
      OR (v_task.last_reconciliation_outcome='confirmed_not_applied' AND v_task.operational_status='processing' AND v_task.active_sync)
    )
  ) THEN RAISE EXCEPTION 'Previous integration attempt is not retry-eligible' USING ERRCODE='55000'; END IF;
  UPDATE public.integration_sync_tasks SET attempt_count=attempt_count+1,current_attempt_id=pg_catalog.gen_random_uuid(),current_attempt_number=attempt_count+1,current_provider_attempt_phase='prepared',current_attempt_outcome=NULL,current_attempt_prepared_at=v_now,current_attempt_started_at=NULL WHERE id=p_task_id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(
    NULL,'system','integration_sync_attempt_prepared','integration_sync_task',v_task.id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',v_task.current_attempt_id,'reconciliation_id',NULL,
      'previous_status','processing','resulting_status','processing','provider_outcome',NULL,
      'reconciliation_outcome',NULL,'error_code',NULL,'attempt_number',v_task.current_attempt_number,'worker_id',p_worker_id)
  );
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.start_integration_sync_attempt(p_task_id uuid,p_worker_id text,p_claim_token uuid)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_now timestamptz:=pg_catalog.clock_timestamp();
BEGIN
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF p_task_id IS NULL OR p_worker_id IS NULL OR p_claim_token IS NULL OR pg_catalog.char_length(p_worker_id)>128 OR NOT FOUND OR v_task.operational_status<>'processing' OR v_task.locked_by<>p_worker_id OR v_task.claim_token<>p_claim_token OR v_task.lease_expires_at<=v_now OR v_task.current_provider_attempt_phase<>'prepared' THEN RAISE EXCEPTION 'Integration task is not eligible for start' USING ERRCODE='40001'; END IF;
  UPDATE public.integration_sync_tasks SET current_provider_attempt_phase='started',current_attempt_started_at=v_now WHERE id=p_task_id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(
    NULL,'system','integration_sync_attempt_started','integration_sync_task',v_task.id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',v_task.current_attempt_id,'reconciliation_id',NULL,
      'previous_status','processing','resulting_status','processing','provider_outcome',NULL,
      'reconciliation_outcome',NULL,'error_code',NULL,'attempt_number',v_task.current_attempt_number,'worker_id',p_worker_id)
  );
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.complete_integration_sync_attempt(p_task_id uuid,p_worker_id text,p_claim_token uuid,p_provider_outcome text,p_provider_attempt_reference text DEFAULT NULL,p_provider_row_locator text DEFAULT NULL,p_error_code text DEFAULT NULL,p_error_summary text DEFAULT NULL)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_now timestamptz:=pg_catalog.clock_timestamp(); v_status text; v_active boolean; v_req boolean;
BEGIN
  IF p_task_id IS NULL OR p_worker_id IS NULL OR p_claim_token IS NULL OR p_provider_outcome IS NULL OR p_worker_id = '' OR pg_catalog.char_length(p_worker_id)>128 OR p_provider_outcome NOT IN ('confirmed_success','confirmed_failure','uncertain') THEN RAISE EXCEPTION 'Ordinary worker completion cannot declare not_attempted' USING ERRCODE='22023'; END IF;
  -- The application-server/provider adapter must verify this evidence before
  -- invoking the worker boundary. SQL can require the bounded evidence fields,
  -- but cannot independently query Google Sheets or authenticate a provider.
  IF p_provider_outcome='confirmed_success' AND (p_provider_attempt_reference IS NULL OR p_provider_row_locator IS NULL) THEN RAISE EXCEPTION 'Confirmed success requires verified provider reference and row locator' USING ERRCODE='22023'; END IF;
  IF p_provider_outcome='confirmed_failure'
     AND (p_provider_attempt_reference IS NULL OR pg_catalog.btrim(p_provider_attempt_reference) = '') THEN
    RAISE EXCEPTION 'Confirmed failure requires a verified provider evidence reference' USING ERRCODE='22023';
  END IF;
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.operational_status<>'processing' OR v_task.locked_by<>p_worker_id OR v_task.claim_token<>p_claim_token OR v_task.lease_expires_at<=v_now OR v_task.current_attempt_id IS NULL OR v_task.current_provider_attempt_phase <> 'started' THEN RAISE EXCEPTION 'Stale or invalid integration attempt' USING ERRCODE='40001'; END IF;
  IF p_provider_outcome='confirmed_success' THEN v_status:='synced';v_active:=false;v_req:=false; ELSIF p_provider_outcome='uncertain' THEN v_status:='failed';v_active:=true;v_req:=true; ELSIF p_provider_outcome='confirmed_failure' AND v_task.attempt_count < v_task.max_attempts THEN v_status:='retry_wait';v_active:=true;v_req:=false; ELSE v_status:='failed';v_active:=false;v_req:=false; END IF;
  INSERT INTO public.integration_sync_attempts(id,integration_sync_task_id,attempt_number,worker_id,attempt_phase,prepared_at,started_at,completed_at,provider_outcome,provider_attempt_reference,provider_row_locator,error_code,error_summary) VALUES(v_task.current_attempt_id,v_task.id,v_task.current_attempt_number,p_worker_id,v_task.current_provider_attempt_phase,v_task.current_attempt_prepared_at,v_task.current_attempt_started_at,v_now,p_provider_outcome,p_provider_attempt_reference,p_provider_row_locator,p_error_code,p_error_summary);
  UPDATE public.integration_sync_tasks SET operational_status=v_status,active_sync=v_active,reconciliation_required=v_req,current_provider_attempt_phase='completed',current_attempt_outcome=p_provider_outcome,locked_at=NULL,locked_by=NULL,lease_expires_at=NULL,claim_token=NULL,completed_at=CASE WHEN v_status='synced' THEN v_now ELSE NULL END,available_at=CASE WHEN v_status='retry_wait' THEN v_now+pg_catalog.make_interval(secs=>30) ELSE NULL END,last_error_code=p_error_code,last_error_summary=p_error_summary WHERE id=v_task.id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(
    NULL,'system',CASE p_provider_outcome
      WHEN 'confirmed_success' THEN 'integration_sync_attempt_confirmed_success'
      WHEN 'confirmed_failure' THEN 'integration_sync_attempt_confirmed_failure'
      ELSE 'integration_sync_attempt_uncertain' END,
    'integration_sync_attempt',v_task.current_attempt_id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',v_task.current_attempt_id,'reconciliation_id',NULL,
      'previous_status','processing','resulting_status',v_status,'provider_outcome',p_provider_outcome,
      'reconciliation_outcome',NULL,'error_code',p_error_code,'attempt_number',v_task.current_attempt_number,'worker_id',p_worker_id)
  );
  IF p_provider_outcome = 'confirmed_failure' THEN
    PERFORM public.integration_sync_audit_insert(
      NULL,'system',CASE WHEN v_status='retry_wait' THEN 'integration_sync_retried' ELSE 'integration_sync_permanently_failed' END,
      'integration_sync_task',v_task.id,
      pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',v_task.current_attempt_id,'reconciliation_id',NULL,
        'previous_status','processing','resulting_status',v_status,'provider_outcome',p_provider_outcome,
        'reconciliation_outcome',NULL,'error_code',p_error_code,'attempt_number',v_task.current_attempt_number,'worker_id',p_worker_id)
    );
  END IF;
  RETURN v_task;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reconcile_integration_sync(p_task_id uuid,p_attempt_id uuid,p_admin_profile_id uuid,p_reconciliation_idempotency_key text,p_outcome text,p_evidence_type text,p_evidence_summary text,p_provider_operation_reference text,p_evidence_task_id uuid,p_evidence_attempt_id uuid,p_evidence_destination_id uuid,p_evidence_spreadsheet_id text,p_evidence_sheet_gid bigint,p_evidence_snapshot_hash text,p_evidence_destination_snapshot_hash text,p_observed_at timestamptz,p_matched_row_count integer,p_duplicate_row_count integer)
RETURNS public.integration_sync_reconciliations LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_attempt public.integration_sync_attempts%ROWTYPE; v_dest public.integration_destinations%ROWTYPE; v_row public.integration_sync_reconciliations%ROWTYPE; v_status text; v_active boolean; v_req boolean;
BEGIN
  PERFORM public.integration_sync_require_admin(p_admin_profile_id);
  IF p_reconciliation_idempotency_key IS NULL OR pg_catalog.btrim(p_reconciliation_idempotency_key)='' OR pg_catalog.char_length(p_reconciliation_idempotency_key)>256 OR p_outcome NOT IN ('confirmed_applied','confirmed_not_applied','unresolved') OR p_evidence_summary IS NULL OR pg_catalog.btrim(p_evidence_summary)='' OR p_observed_at IS NULL OR p_observed_at > pg_catalog.clock_timestamp() OR p_matched_row_count < 0 OR p_duplicate_row_count < 0 THEN RAISE EXCEPTION 'Invalid reconciliation evidence' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Integration task does not exist' USING ERRCODE='23503'; END IF;
  SELECT * INTO v_row FROM public.integration_sync_reconciliations
   WHERE integration_sync_task_id=p_task_id AND reconciliation_idempotency_key=pg_catalog.btrim(p_reconciliation_idempotency_key)
   FOR UPDATE;
  IF FOUND THEN
    IF v_row.integration_sync_attempt_id IS DISTINCT FROM p_attempt_id
       OR v_row.outcome IS DISTINCT FROM p_outcome
       OR v_row.evidence_type IS DISTINCT FROM p_evidence_type
       OR v_row.evidence_summary IS DISTINCT FROM pg_catalog.btrim(p_evidence_summary)
       OR v_row.provider_operation_reference IS DISTINCT FROM p_provider_operation_reference
       OR v_row.evidence_task_id IS DISTINCT FROM p_evidence_task_id
       OR v_row.evidence_attempt_id IS DISTINCT FROM p_evidence_attempt_id
       OR v_row.evidence_destination_id IS DISTINCT FROM p_evidence_destination_id
       OR v_row.evidence_spreadsheet_id IS DISTINCT FROM p_evidence_spreadsheet_id
       OR v_row.evidence_sheet_gid IS DISTINCT FROM p_evidence_sheet_gid
       OR v_row.evidence_snapshot_hash IS DISTINCT FROM p_evidence_snapshot_hash
       OR v_row.evidence_destination_snapshot_hash IS DISTINCT FROM p_evidence_destination_snapshot_hash
       OR v_row.observed_at IS DISTINCT FROM p_observed_at
       OR v_row.matched_row_count IS DISTINCT FROM p_matched_row_count
       OR v_row.duplicate_row_count IS DISTINCT FROM p_duplicate_row_count THEN
      RAISE EXCEPTION 'Reconciliation idempotency key reuse has different evidence' USING ERRCODE='23505';
    END IF;
    RETURN v_row;
  END IF;
  SELECT * INTO v_attempt FROM public.integration_sync_attempts WHERE id=p_attempt_id AND integration_sync_task_id=p_task_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Finalized integration attempt does not exist' USING ERRCODE='23503'; END IF;
  SELECT * INTO v_dest FROM public.integration_destinations WHERE id=v_task.destination_id FOR SHARE;
  IF NOT FOUND OR v_task.operational_status<>'failed' OR v_task.current_attempt_outcome<>'uncertain' OR NOT v_task.reconciliation_required OR v_attempt.provider_outcome<>'uncertain' THEN RAISE EXCEPTION 'Task is not eligible for reconciliation' USING ERRCODE='55000'; END IF;
  IF p_evidence_task_id IS DISTINCT FROM p_task_id OR p_evidence_attempt_id IS DISTINCT FROM p_attempt_id OR p_evidence_destination_id IS DISTINCT FROM v_task.destination_id OR p_evidence_spreadsheet_id IS DISTINCT FROM v_dest.spreadsheet_id OR p_evidence_sheet_gid IS DISTINCT FROM v_dest.sheet_gid OR p_evidence_snapshot_hash IS DISTINCT FROM v_task.approved_payload_hash OR p_evidence_destination_snapshot_hash IS DISTINCT FROM v_task.approved_destination_snapshot_hash THEN RAISE EXCEPTION 'Reconciliation evidence identity mismatch' USING ERRCODE='23514'; END IF;
  IF p_outcome = 'confirmed_applied' THEN
    IF p_evidence_type = 'single_row_snapshot_match' AND (p_matched_row_count <> 1 OR p_duplicate_row_count <> 0) THEN
      RAISE EXCEPTION 'Row evidence must identify exactly one managed row' USING ERRCODE='23514';
    ELSIF p_evidence_type = 'provider_operation_reference' AND (p_provider_operation_reference IS NULL OR p_duplicate_row_count <> 0) THEN
      RAISE EXCEPTION 'Provider-reference evidence is incomplete' USING ERRCODE='23514';
    ELSIF p_evidence_type NOT IN ('single_row_snapshot_match','provider_operation_reference') THEN
      RAISE EXCEPTION 'Evidence type cannot confirm application' USING ERRCODE='23514';
    END IF;
  ELSIF p_outcome = 'confirmed_not_applied' THEN
    IF p_evidence_type NOT IN ('provider_negative_confirmation','provider_adapter_guarantee') OR p_matched_row_count <> 0 OR p_duplicate_row_count <> 0 THEN
      RAISE EXCEPTION 'Negative evidence is incomplete or contradictory' USING ERRCODE='23514';
    END IF;
  ELSIF p_evidence_type <> 'insufficient_evidence' THEN
    RAISE EXCEPTION 'Unresolved reconciliation requires insufficient_evidence' USING ERRCODE='23514';
  END IF;
  IF p_outcome='confirmed_applied' THEN v_status:='synced';v_active:=false;v_req:=false; ELSIF p_outcome='confirmed_not_applied' THEN v_status:='queued';v_active:=true;v_req:=false; ELSE v_status:='failed';v_active:=true;v_req:=true; END IF;
  INSERT INTO public.integration_sync_reconciliations(reconciliation_idempotency_key,integration_sync_task_id,integration_sync_attempt_id,evidence_task_id,evidence_attempt_id,evidence_destination_id,evidence_spreadsheet_id,evidence_sheet_gid,evidence_snapshot_hash,evidence_destination_snapshot_hash,observed_at,matched_row_count,duplicate_row_count,outcome,evidence_type,evidence_summary,provider_operation_reference,admin_profile_id,previous_status,resulting_status,previous_reconciliation_required,resulting_reconciliation_required,resulting_active_sync) VALUES(pg_catalog.btrim(p_reconciliation_idempotency_key),p_task_id,p_attempt_id,p_task_id,p_attempt_id,v_task.destination_id,p_evidence_spreadsheet_id,p_evidence_sheet_gid,p_evidence_snapshot_hash,p_evidence_destination_snapshot_hash,p_observed_at,p_matched_row_count,p_duplicate_row_count,p_outcome,p_evidence_type,pg_catalog.btrim(p_evidence_summary),p_provider_operation_reference,p_admin_profile_id,v_task.operational_status,v_status,v_task.reconciliation_required,v_req,v_active) RETURNING * INTO v_row;
  UPDATE public.integration_sync_tasks SET operational_status=v_status,active_sync=v_active,reconciliation_required=v_req,last_reconciliation_id=v_row.id,last_reconciliation_outcome=p_outcome,completed_at=CASE WHEN v_status='synced' THEN pg_catalog.clock_timestamp() ELSE NULL END,available_at=CASE WHEN v_status='queued' THEN pg_catalog.clock_timestamp() ELSE NULL END WHERE id=p_task_id;
  PERFORM public.integration_sync_audit_insert(
    p_admin_profile_id,'user','integration_sync_reconciliation_submitted',
    'integration_sync_reconciliation',v_row.id,
    pg_catalog.jsonb_build_object('task_id',p_task_id,'attempt_id',p_attempt_id,'reconciliation_id',v_row.id,
      'previous_status','failed','resulting_status',v_status,'provider_outcome','uncertain',
      'reconciliation_outcome',p_outcome,'error_code',NULL,'attempt_number',v_attempt.attempt_number,'worker_id',NULL)
  );
  PERFORM public.integration_sync_audit_insert(
    p_admin_profile_id,'user',CASE p_outcome
      WHEN 'confirmed_applied' THEN 'integration_sync_reconciliation_confirmed_applied'
      WHEN 'confirmed_not_applied' THEN 'integration_sync_reconciliation_confirmed_not_applied'
      ELSE 'integration_sync_reconciliation_unresolved' END,
    'integration_sync_reconciliation',v_row.id,
    pg_catalog.jsonb_build_object('task_id',p_task_id,'attempt_id',p_attempt_id,'reconciliation_id',v_row.id,
      'previous_status','failed','resulting_status',v_status,'provider_outcome','uncertain',
      'reconciliation_outcome',p_outcome,'error_code',NULL,'attempt_number',v_attempt.attempt_number,'worker_id',NULL)
  );
  RETURN v_row;
END;
$function$;

-- Expired-lease recovery is deliberately a separate function. It has no grant
-- to ordinary workers or service_role because the repository contains no
-- trusted recovery principal. Deployment must provide that separately before
-- this function can be invoked. Without durable provider-start evidence, a
-- prepared attempt is conservatively finalized uncertain.
CREATE OR REPLACE FUNCTION public.recover_expired_integration_sync_task(p_task_id uuid)
RETURNS public.integration_sync_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_task public.integration_sync_tasks%ROWTYPE; v_now timestamptz:=pg_catalog.clock_timestamp(); v_outcome text; v_worker_id text;
BEGIN
  SELECT * INTO v_task FROM public.integration_sync_tasks WHERE id=p_task_id FOR UPDATE;
  IF NOT FOUND OR v_task.operational_status<>'processing' OR v_task.lease_expires_at IS NULL OR v_task.lease_expires_at>=v_now THEN RAISE EXCEPTION 'Task has no eligible expired lease' USING ERRCODE='40001'; END IF;
  v_worker_id := v_task.locked_by;
  IF v_task.current_attempt_id IS NULL THEN
    UPDATE public.integration_sync_tasks SET operational_status='queued',active_sync=true,reconciliation_required=false,locked_at=NULL,locked_by=NULL,lease_expires_at=NULL,claim_token=NULL,available_at=v_now WHERE id=v_task.id RETURNING * INTO v_task;
    PERFORM public.integration_sync_audit_insert(NULL,'system','integration_sync_lease_recovered','integration_sync_task',v_task.id,
      pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',NULL,'reconciliation_id',NULL,'previous_status','processing','resulting_status','queued','provider_outcome',NULL,'reconciliation_outcome',NULL,'error_code','expired_lease','attempt_number',NULL,'worker_id',v_worker_id));
    RETURN v_task;
  END IF;
  IF v_task.current_attempt_number IS NULL OR v_task.current_provider_attempt_phase NOT IN ('prepared','started') THEN RAISE EXCEPTION 'Expired task attempt projection is inconsistent' USING ERRCODE='55000'; END IF;
  v_outcome := 'uncertain';
  INSERT INTO public.integration_sync_attempts(id,integration_sync_task_id,attempt_number,worker_id,attempt_phase,prepared_at,started_at,completed_at,provider_outcome,error_code,error_summary) VALUES(v_task.current_attempt_id,v_task.id,v_task.current_attempt_number,v_worker_id,v_task.current_provider_attempt_phase,v_task.current_attempt_prepared_at,v_task.current_attempt_started_at,v_now,v_outcome,'expired_lease','Provider side effect cannot be ruled out');
  UPDATE public.integration_sync_tasks SET operational_status='failed',active_sync=true,reconciliation_required=true,current_provider_attempt_phase='completed',current_attempt_outcome=v_outcome,locked_at=NULL,locked_by=NULL,lease_expires_at=NULL,claim_token=NULL,available_at=NULL WHERE id=v_task.id RETURNING * INTO v_task;
  PERFORM public.integration_sync_audit_insert(NULL,'system','integration_sync_lease_recovered','integration_sync_attempt',v_task.current_attempt_id,
    pg_catalog.jsonb_build_object('task_id',v_task.id,'attempt_id',v_task.current_attempt_id,'reconciliation_id',NULL,'previous_status','processing','resulting_status','failed','provider_outcome',v_outcome,'reconciliation_outcome',NULL,'error_code','expired_lease','attempt_number',v_task.current_attempt_number,'worker_id',v_worker_id));
  RETURN v_task;
END;
$function$;

-- Trusted scheduler boundary: pg_cron runs this private wrapper as its
-- database-owned scheduler identity. The wrapper is not executable by any
-- API role, including service_role. Each task is isolated in a subtransaction
-- so one malformed task cannot prevent the remaining expired tasks from being
-- attempted or erase the recovery function's append-only audit outcome.
CREATE OR REPLACE FUNCTION public.run_expired_integration_sync_recovery(p_batch_size integer DEFAULT 50)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_task_id uuid;
  v_recovered integer := 0;
BEGIN
  IF p_batch_size IS NULL OR p_batch_size NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Recovery batch size must be between 1 and 100' USING ERRCODE = '22023';
  END IF;

  FOR v_task_id IN
    SELECT t.id
      FROM public.integration_sync_tasks AS t
     WHERE t.operational_status = 'processing'
       AND t.lease_expires_at IS NOT NULL
       AND t.lease_expires_at < pg_catalog.clock_timestamp()
     ORDER BY t.lease_expires_at, t.id
     LIMIT p_batch_size
     FOR UPDATE SKIP LOCKED
  LOOP
    BEGIN
      PERFORM public.recover_expired_integration_sync_task(v_task_id);
      v_recovered := v_recovered + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE LOG 'Integration sync recovery failed for task %, SQLSTATE %, error %',
        v_task_id, SQLSTATE, SQLERRM;
    END;
  END LOOP;

  RAISE LOG 'Integration sync recovery sweep completed; recovered % task(s)', v_recovered;
  RETURN v_recovered;
END;
$function$;

-- Supabase deployments must verify that pg_cron is enabled and that its
-- scheduler identity is the trusted database owner before executing 0009.
CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;
DO $schedule$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM cron.job WHERE jobname = 'xk-integration-sync-recovery'
  ) THEN
    PERFORM cron.schedule(
      'xk-integration-sync-recovery',
      '* * * * *',
      'SELECT public.run_expired_integration_sync_recovery(50);'
    );
  END IF;
END;
$schedule$;

-- Retention boundary: no duration is invented here. Any future purge must be
-- an explicitly approved workflow and must not update/delete immutable history
-- or silently alter an approved snapshot. These tables are therefore retained
-- by restrictive foreign keys until a separately approved purge design exists.

ALTER TABLE public.integration_destinations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.integration_sync_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.integration_sync_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.integration_sync_reconciliations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.integration_destinations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.integration_sync_tasks FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.integration_sync_attempts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.integration_sync_reconciliations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.integration_sync_audit_insert(uuid,text,text,text,uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.integration_sync_require_admin(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.integration_sync_validate_payload(jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.read_integration_sync_approval_source(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.integration_sync_jcs_sha256(text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.integration_sync_approved_operation_key(text,uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_integration_destination(uuid,uuid,text,text,text,text,text,bigint,text,text,jsonb,jsonb,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_integration_destination(uuid,uuid,text,text,text,text,text,bigint,text,text,jsonb,jsonb,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.update_integration_destination(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_integration_destination(uuid,uuid,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.deactivate_integration_destination(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deactivate_integration_destination(uuid,uuid) TO service_role;

REVOKE ALL ON FUNCTION public.request_integration_sync(uuid,uuid,text,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_integration_sync(uuid,uuid,text,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.approve_integration_sync(uuid,uuid,jsonb,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_integration_sync(uuid,uuid,jsonb,text,text,text,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.read_integration_sync_approval_source(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.reject_integration_sync(uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reject_integration_sync(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.claim_integration_sync_tasks(text,integer,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_integration_sync_tasks(text,integer,integer) TO service_role;
REVOKE ALL ON FUNCTION public.renew_integration_sync_lease(uuid,text,uuid,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.renew_integration_sync_lease(uuid,text,uuid,integer) TO service_role;
REVOKE ALL ON FUNCTION public.prepare_integration_sync_attempt(uuid,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_integration_sync_attempt(uuid,text,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.start_integration_sync_attempt(uuid,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_integration_sync_attempt(uuid,text,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.complete_integration_sync_attempt(uuid,text,uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_integration_sync_attempt(uuid,text,uuid,text,text,text,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.reconcile_integration_sync(uuid,uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,text,bigint,text,text,timestamptz,integer,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_integration_sync(uuid,uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,text,bigint,text,text,timestamptz,integer,integer) TO service_role;
REVOKE ALL ON FUNCTION public.recover_expired_integration_sync_task(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.run_expired_integration_sync_recovery(integer) FROM PUBLIC, anon, authenticated, service_role;

