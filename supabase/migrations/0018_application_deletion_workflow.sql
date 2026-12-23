-- XK Recruiter Dashboard
-- Migration 0018: application-only deletion requests, approval, and execution
--
-- This workflow deliberately keeps the application row as an anonymised
-- tombstone. Candidate rows and shared job records are never deleted.

ALTER TABLE public.applications
  ADD COLUMN deletion_state text NOT NULL DEFAULT 'active',
  ADD COLUMN deleted_at timestamptz,
  ADD COLUMN deleted_by_request_id uuid;

ALTER TABLE public.applications
  ADD CONSTRAINT applications_deletion_state_check
    CHECK (deletion_state IN ('active', 'deleted')),
  ADD CONSTRAINT applications_deletion_state_time_check
    CHECK ((deletion_state = 'active' AND deleted_at IS NULL)
      OR (deletion_state = 'deleted' AND deleted_at IS NOT NULL));

CREATE INDEX applications_active_created_at_idx
  ON public.applications (created_at DESC, id)
  WHERE deletion_state = 'active';

CREATE TABLE public.application_deletion_requests (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  requester_profile_id uuid NOT NULL,
  request_idempotency_key text NOT NULL,
  reason text NOT NULL,
  state text NOT NULL DEFAULT 'pending',
  approved_by uuid,
  approved_at timestamptz,
  decision_reason text,
  cancelled_by uuid,
  cancelled_at timestamptz,
  cancellation_reason text,
  blocked_reason text,
  execution_key text,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  completed_at timestamptz,
  CONSTRAINT application_deletion_requests_pkey PRIMARY KEY (id),
  CONSTRAINT application_deletion_requests_application_fkey FOREIGN KEY (application_id)
    REFERENCES public.applications(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_requests_requester_fkey FOREIGN KEY (requester_profile_id)
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_requests_approver_fkey FOREIGN KEY (approved_by)
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_requests_canceller_fkey FOREIGN KEY (cancelled_by)
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_requests_key_check CHECK (pg_catalog.btrim(request_idempotency_key) <> ''),
  CONSTRAINT application_deletion_requests_reason_check CHECK (pg_catalog.btrim(reason) <> ''),
  CONSTRAINT application_deletion_requests_state_check CHECK (state IN ('pending','approved','rejected','cancelled','executing','blocked','failed','completed')),
  CONSTRAINT application_deletion_requests_decision_shape_check CHECK (
    (state IN ('approved','executing','blocked','failed','completed') AND approved_by IS NOT NULL AND approved_at IS NOT NULL)
    OR state IN ('pending','rejected','cancelled')
  ),
  CONSTRAINT application_deletion_requests_cancel_shape_check CHECK (
    (cancelled_by IS NULL AND cancelled_at IS NULL AND cancellation_reason IS NULL)
    OR (cancelled_by IS NOT NULL AND cancelled_at IS NOT NULL AND cancellation_reason IS NOT NULL
      AND pg_catalog.btrim(cancellation_reason) <> '')
  )
);

CREATE UNIQUE INDEX application_deletion_requests_key_uq
  ON public.application_deletion_requests(request_idempotency_key);
CREATE UNIQUE INDEX application_deletion_requests_open_application_uq
  ON public.application_deletion_requests(application_id)
  WHERE state IN ('pending','approved','executing','blocked','failed');
CREATE INDEX application_deletion_requests_state_created_idx
  ON public.application_deletion_requests(state, created_at DESC, id);

CREATE TABLE public.application_deletion_audit (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  request_id uuid NOT NULL,
  application_id uuid NOT NULL,
  event_type text NOT NULL,
  actor_profile_id uuid,
  actor_type text NOT NULL,
  decision text,
  reason text,
  outcome text,
  removed_categories jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CONSTRAINT application_deletion_audit_pkey PRIMARY KEY (id),
  CONSTRAINT application_deletion_audit_request_fkey FOREIGN KEY (request_id)
    REFERENCES public.application_deletion_requests(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_audit_application_fkey FOREIGN KEY (application_id)
    REFERENCES public.applications(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_audit_actor_fkey FOREIGN KEY (actor_profile_id)
    REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_audit_event_check CHECK (event_type IN ('requested','approved','rejected','cancelled','execution_started','blocked','execution_failed','completed')),
  CONSTRAINT application_deletion_audit_actor_check CHECK ((actor_type = 'user' AND actor_profile_id IS NOT NULL) OR (actor_type = 'system' AND actor_profile_id IS NULL)),
  CONSTRAINT application_deletion_audit_categories_check CHECK (pg_catalog.jsonb_typeof(removed_categories) = 'array'),
  CONSTRAINT application_deletion_audit_reason_check CHECK (reason IS NULL OR pg_catalog.char_length(reason) <= 2000)
);

CREATE INDEX application_deletion_audit_request_created_idx
  ON public.application_deletion_audit(request_id, created_at, id);

CREATE TABLE public.application_deletion_attempts (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  request_id uuid NOT NULL,
  attempt_number integer NOT NULL,
  status text NOT NULL,
  execution_key text NOT NULL,
  blocker_code text,
  error_code text,
  error_summary text,
  removed_categories jsonb NOT NULL DEFAULT '[]'::jsonb,
  started_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  completed_at timestamptz,
  CONSTRAINT application_deletion_attempts_pkey PRIMARY KEY (id),
  CONSTRAINT application_deletion_attempts_request_fkey FOREIGN KEY (request_id)
    REFERENCES public.application_deletion_requests(id) ON DELETE RESTRICT,
  CONSTRAINT application_deletion_attempts_key_uq UNIQUE (request_id, attempt_number),
  CONSTRAINT application_deletion_attempts_status_check CHECK (status IN ('started','blocked','completed','failed')),
  CONSTRAINT application_deletion_attempts_categories_check CHECK (pg_catalog.jsonb_typeof(removed_categories) = 'array'),
  CONSTRAINT application_deletion_attempts_error_check CHECK (error_summary IS NULL OR pg_catalog.char_length(error_summary) <= 500)
);

CREATE OR REPLACE FUNCTION public.application_deletion_require_actor(
  p_profile_id uuid, p_application_id uuid, p_allow_admin boolean DEFAULT true
)
RETURNS public.profiles
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_profile public.profiles%ROWTYPE; v_assigned uuid;
BEGIN
  SELECT * INTO v_profile FROM public.profiles WHERE id = p_profile_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role NOT IN ('admin','recruiter') THEN
    RAISE EXCEPTION 'Deletion actor is not authorized' USING ERRCODE = '42501';
  END IF;
  SELECT assigned_recruiter_id INTO v_assigned FROM public.applications WHERE id = p_application_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Application does not exist' USING ERRCODE = '23503'; END IF;
  IF v_profile.role <> 'admin' AND v_assigned IS DISTINCT FROM p_profile_id THEN
    RAISE EXCEPTION 'Recruiters may request deletion only for assigned applications' USING ERRCODE = '42501';
  END IF;
  RETURN v_profile;
END;
$function$;

CREATE OR REPLACE FUNCTION public.application_deletion_audit_insert(
  p_request_id uuid, p_application_id uuid, p_event_type text, p_actor_profile_id uuid,
  p_actor_type text, p_decision text, p_reason text, p_outcome text,
  p_removed_categories jsonb DEFAULT '[]'::jsonb
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
BEGIN
  INSERT INTO public.application_deletion_audit(request_id,application_id,event_type,actor_profile_id,actor_type,decision,reason,outcome,removed_categories)
  VALUES (p_request_id,p_application_id,p_event_type,p_actor_profile_id,p_actor_type,p_decision,p_reason,p_outcome,COALESCE(p_removed_categories,'[]'::jsonb));
END;
$function$;

CREATE OR REPLACE FUNCTION public.request_application_deletion(
  p_application_id uuid, p_requester_profile_id uuid, p_reason text, p_request_idempotency_key text
)
RETURNS public.application_deletion_requests
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_existing public.application_deletion_requests%ROWTYPE; v_request public.application_deletion_requests%ROWTYPE; v_profile public.profiles%ROWTYPE; v_deleted text;
BEGIN
  IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' OR pg_catalog.char_length(p_reason) > 2000 THEN RAISE EXCEPTION 'Deletion reason is required' USING ERRCODE = '22023'; END IF;
  IF p_request_idempotency_key IS NULL OR pg_catalog.btrim(p_request_idempotency_key) = '' THEN RAISE EXCEPTION 'Deletion request key is required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_existing FROM public.application_deletion_requests WHERE request_idempotency_key = p_request_idempotency_key FOR SHARE;
  IF FOUND THEN
    IF v_existing.application_id IS DISTINCT FROM p_application_id OR v_existing.requester_profile_id IS DISTINCT FROM p_requester_profile_id THEN RAISE EXCEPTION 'Deletion request key is already used' USING ERRCODE = '23505'; END IF;
    RETURN v_existing;
  END IF;
  v_profile := public.application_deletion_require_actor(p_requester_profile_id,p_application_id,true);
  SELECT deletion_state INTO v_deleted FROM public.applications WHERE id = p_application_id FOR UPDATE;
  IF v_deleted <> 'active' THEN RAISE EXCEPTION 'Deleted applications cannot receive deletion requests' USING ERRCODE = '55000'; END IF;
  INSERT INTO public.application_deletion_requests(application_id,requester_profile_id,request_idempotency_key,reason)
  VALUES(p_application_id,p_requester_profile_id,pg_catalog.btrim(p_request_idempotency_key),pg_catalog.btrim(p_reason)) RETURNING * INTO v_request;
  PERFORM public.application_deletion_audit_insert(v_request.id,p_application_id,'requested',p_requester_profile_id,'user',NULL,p_reason,NULL);
  RETURN v_request;
END;
$function$;

CREATE OR REPLACE FUNCTION public.decide_application_deletion(
  p_request_id uuid, p_admin_profile_id uuid, p_decision text, p_reason text DEFAULT NULL
)
RETURNS public.application_deletion_requests
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_request public.application_deletion_requests%ROWTYPE; v_admin public.profiles%ROWTYPE;
BEGIN
  SELECT * INTO v_admin FROM public.profiles WHERE id=p_admin_profile_id FOR SHARE;
  IF NOT FOUND OR NOT v_admin.is_active OR v_admin.role <> 'admin' THEN RAISE EXCEPTION 'Only active administrators may decide deletion requests' USING ERRCODE='42501'; END IF;
  IF p_decision NOT IN ('approved','rejected') THEN RAISE EXCEPTION 'Unsupported deletion decision' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_request FROM public.application_deletion_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.state <> 'pending' THEN RAISE EXCEPTION 'Deletion request is not pending' USING ERRCODE='55000'; END IF;
  IF v_request.requester_profile_id = p_admin_profile_id THEN RAISE EXCEPTION 'A requester cannot decide their own deletion request' USING ERRCODE='42501'; END IF;
  IF p_decision = 'rejected' AND (p_reason IS NULL OR pg_catalog.btrim(p_reason) = '') THEN RAISE EXCEPTION 'Rejection reason is required' USING ERRCODE='22023'; END IF;
  UPDATE public.application_deletion_requests SET state=p_decision, approved_by=CASE WHEN p_decision='approved' THEN p_admin_profile_id ELSE NULL END, approved_at=CASE WHEN p_decision='approved' THEN pg_catalog.clock_timestamp() ELSE NULL END, decision_reason=NULLIF(pg_catalog.btrim(COALESCE(p_reason,'')),''), updated_at=pg_catalog.clock_timestamp() WHERE id=p_request_id RETURNING * INTO v_request;
  PERFORM public.application_deletion_audit_insert(v_request.id,v_request.application_id,p_decision,p_admin_profile_id,'user',p_decision,p_reason,NULL);
  RETURN v_request;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_application_deletion(
  p_request_id uuid, p_actor_profile_id uuid, p_reason text
)
RETURNS public.application_deletion_requests
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_request public.application_deletion_requests%ROWTYPE; v_actor public.profiles%ROWTYPE; v_admin boolean;
BEGIN
  IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'Cancellation reason is required' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_actor FROM public.profiles WHERE id=p_actor_profile_id FOR SHARE;
  IF NOT FOUND OR NOT v_actor.is_active OR v_actor.role NOT IN ('admin','recruiter') THEN RAISE EXCEPTION 'Cancellation actor is not authorized' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_request FROM public.application_deletion_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.state <> 'pending' THEN RAISE EXCEPTION 'Only pending deletion requests can be cancelled' USING ERRCODE='55000'; END IF;
  v_admin := v_actor.role = 'admin';
  IF NOT v_admin AND v_request.requester_profile_id IS DISTINCT FROM p_actor_profile_id THEN RAISE EXCEPTION 'Only the requester or an administrator may cancel' USING ERRCODE='42501'; END IF;
  UPDATE public.application_deletion_requests SET state='cancelled', cancelled_by=p_actor_profile_id, cancelled_at=pg_catalog.clock_timestamp(), cancellation_reason=pg_catalog.btrim(p_reason), updated_at=pg_catalog.clock_timestamp() WHERE id=p_request_id RETURNING * INTO v_request;
  PERFORM public.application_deletion_audit_insert(v_request.id,v_request.application_id,'cancelled',p_actor_profile_id,'user',NULL,p_reason,NULL);
  RETURN v_request;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_application_deletion_requests(p_admin_profile_id uuid, p_state text DEFAULT NULL)
RETURNS TABLE(request_id uuid, application_id uuid, application_ref text, requester_profile_id uuid, requester_name text, state text, reason text, decision_reason text, created_at timestamptz, approved_at timestamptz, completed_at timestamptz, blocked_reason text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_profile public.profiles%ROWTYPE;
BEGIN
  SELECT * INTO v_profile FROM public.profiles WHERE id=p_admin_profile_id FOR SHARE;
  IF NOT FOUND OR NOT v_profile.is_active OR v_profile.role <> 'admin' THEN RAISE EXCEPTION 'Only active administrators may view deletion history' USING ERRCODE='42501'; END IF;
  IF p_state IS NOT NULL AND p_state NOT IN ('pending','approved','rejected','cancelled','executing','blocked','failed','completed') THEN RAISE EXCEPTION 'Invalid deletion state' USING ERRCODE='22023'; END IF;
  RETURN QUERY SELECT r.id,a.id,a.application_ref,r.requester_profile_id,p.full_name,r.state,r.reason,r.decision_reason,r.created_at,r.approved_at,r.completed_at,r.blocked_reason FROM public.application_deletion_requests r JOIN public.applications a ON a.id=r.application_id JOIN public.profiles p ON p.id=r.requester_profile_id WHERE p_state IS NULL OR r.state=p_state ORDER BY r.created_at DESC,r.id DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.execute_application_deletion(p_request_id uuid, p_execution_key text)
RETURNS TABLE(result_state text, blocker_code text, storage_paths text[], removed_categories jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_request public.application_deletion_requests%ROWTYPE; v_app public.applications%ROWTYPE; v_attempt integer; v_blocker text; v_paths text[]; v_categories jsonb := '[]'::jsonb; v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  IF pg_catalog.current_setting('role') <> 'service_role' THEN RAISE EXCEPTION 'Deletion execution is restricted to the trusted server process' USING ERRCODE='42501'; END IF;
  IF p_execution_key IS NULL OR pg_catalog.btrim(p_execution_key) = '' THEN RAISE EXCEPTION 'Execution key is required' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_request FROM public.application_deletion_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.state NOT IN ('approved','blocked','failed') THEN RAISE EXCEPTION 'Deletion request is not executable' USING ERRCODE='55000'; END IF;
  SELECT * INTO v_app FROM public.applications WHERE id=v_request.application_id FOR UPDATE;
  IF v_app.deletion_state='deleted' THEN
    UPDATE public.application_deletion_requests SET state='completed', completed_at=COALESCE(completed_at,v_now), updated_at=v_now WHERE id=v_request.id;
    RETURN QUERY SELECT 'completed'::text,NULL::text,ARRAY[]::text[],'[]'::jsonb; RETURN;
  END IF;
  SELECT COALESCE(array_agg(storage_path),ARRAY[]::text[]) INTO v_paths FROM public.cv_versions WHERE application_id=v_app.id;
  SELECT CASE
    WHEN EXISTS (SELECT 1 FROM public.processing_jobs WHERE application_id=v_app.id AND status IN ('queued','processing','retry_wait','needs_manual_review')) THEN 'processing_pending'
    WHEN EXISTS (SELECT 1 FROM public.integration_sync_tasks WHERE application_id=v_app.id AND (request_state <> 'rejected' AND (active_sync OR reconciliation_required OR operational_status IN ('queued','processing','retry_wait','failed')))) THEN 'integration_unresolved'
    WHEN EXISTS (SELECT 1 FROM public.email_tasks WHERE application_id=v_app.id AND status NOT IN ('sent','cancelled')) THEN 'email_pending'
    WHEN EXISTS (SELECT 1 FROM public.email_dispatch_intents i JOIN public.email_tasks t ON t.id=i.email_task_id WHERE t.application_id=v_app.id AND i.status IN ('created','submitted','uncertain','held')) THEN 'email_outcome_uncertain'
    ELSE NULL END INTO v_blocker;
  SELECT COALESCE(MAX(attempt_number),0)+1 INTO v_attempt FROM public.application_deletion_attempts WHERE request_id=v_request.id;
  IF v_blocker IS NOT NULL THEN
    INSERT INTO public.application_deletion_attempts(request_id,attempt_number,status,execution_key,blocker_code,completed_at) VALUES(v_request.id,v_attempt,'blocked',p_execution_key,v_blocker,v_now);
    UPDATE public.application_deletion_requests SET state='blocked',blocked_reason=v_blocker,execution_key=p_execution_key,updated_at=v_now WHERE id=v_request.id;
    PERFORM public.application_deletion_audit_insert(v_request.id,v_app.id,'blocked',NULL,'system',NULL,NULL,'blocked',jsonb_build_array(v_blocker));
    RETURN QUERY SELECT 'blocked'::text,v_blocker,v_paths,jsonb_build_array(v_blocker); RETURN;
  END IF;
  INSERT INTO public.application_deletion_attempts(request_id,attempt_number,status,execution_key) VALUES(v_request.id,v_attempt,'started',p_execution_key);
  UPDATE public.application_deletion_requests SET state='executing',execution_key=p_execution_key,updated_at=v_now WHERE id=v_request.id;
  PERFORM public.application_deletion_audit_insert(v_request.id,v_app.id,'execution_started',NULL,'system',NULL,NULL,'started', '[]'::jsonb);
  -- CV files are removed by the trusted server after this function returns the
  -- paths. The finalizer performs the database work atomically afterwards.
  RETURN QUERY SELECT 'started'::text,NULL::text,v_paths,'[]'::jsonb;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finalize_application_deletion(p_request_id uuid, p_execution_key text, p_removed_categories jsonb)
RETURNS public.application_deletion_requests
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_request public.application_deletion_requests%ROWTYPE; v_app public.applications%ROWTYPE; v_categories jsonb;
BEGIN
  IF pg_catalog.current_setting('role') <> 'service_role' THEN RAISE EXCEPTION 'Deletion finalization is restricted to the trusted server process' USING ERRCODE='42501'; END IF;
  IF p_removed_categories IS NULL OR pg_catalog.jsonb_typeof(p_removed_categories) <> 'array' THEN RAISE EXCEPTION 'Removed categories must be an array' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_request FROM public.application_deletion_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.state <> 'executing' OR v_request.execution_key IS DISTINCT FROM p_execution_key THEN RAISE EXCEPTION 'Deletion execution lease is invalid' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_app FROM public.applications WHERE id=v_request.application_id FOR UPDATE;
  DELETE FROM public.application_answers WHERE application_id=v_app.id;
  DELETE FROM public.cv_versions WHERE application_id=v_app.id;
  UPDATE public.email_tasks SET recipient_email='redacted+'||id::text||'@invalid',subject='Redacted application email',rendered_payload='{}'::jsonb,last_error=NULL WHERE application_id=v_app.id AND status IN ('sent','cancelled');
  UPDATE public.applications SET deletion_state='deleted',deleted_at=pg_catalog.clock_timestamp(),deleted_by_request_id=v_request.id,application_ref='DELETED-'||v_app.id::text,source='other',source_details=NULL,assigned_recruiter_id=NULL,created_by=NULL,withdrawal_reason=NULL,withdrawn_at=NULL,updated_at=pg_catalog.clock_timestamp() WHERE id=v_app.id;
  v_categories := p_removed_categories;
  UPDATE public.application_deletion_attempts SET status='completed',removed_categories=v_categories,completed_at=pg_catalog.clock_timestamp() WHERE request_id=v_request.id AND execution_key=p_execution_key AND status='started';
  UPDATE public.application_deletion_requests SET state='completed',blocked_reason=NULL,completed_at=pg_catalog.clock_timestamp(),updated_at=pg_catalog.clock_timestamp() WHERE id=v_request.id RETURNING * INTO v_request;
  PERFORM public.application_deletion_audit_insert(v_request.id,v_app.id,'completed',NULL,'system',NULL,NULL,'completed',v_categories);
  RETURN v_request;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_deleted_application_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
BEGIN
  IF OLD.deletion_state = 'deleted' THEN RAISE EXCEPTION 'Deleted applications are immutable' USING ERRCODE='55000'; END IF;
  RETURN NEW;
END;
$function$;
CREATE TRIGGER applications_prevent_deleted_mutation BEFORE UPDATE ON public.applications FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_mutation();

CREATE OR REPLACE FUNCTION public.prevent_deleted_application_child_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_state text;
BEGIN
  SELECT deletion_state INTO v_state FROM public.applications WHERE id=COALESCE(NEW.application_id,OLD.application_id);
  IF v_state='deleted' THEN RAISE EXCEPTION 'Deleted applications cannot receive application data' USING ERRCODE='55000'; END IF;
  RETURN NEW;
END;
$function$;
CREATE TRIGGER cv_versions_prevent_deleted_application BEFORE INSERT OR UPDATE ON public.cv_versions FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_child_mutation();
CREATE TRIGGER application_answers_prevent_deleted_application BEFORE INSERT OR UPDATE ON public.application_answers FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_child_mutation();
CREATE TRIGGER processing_jobs_prevent_deleted_application BEFORE INSERT OR UPDATE ON public.processing_jobs FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_child_mutation();
CREATE TRIGGER integration_sync_tasks_prevent_deleted_application BEFORE INSERT OR UPDATE ON public.integration_sync_tasks FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_child_mutation();
CREATE TRIGGER email_tasks_prevent_deleted_application BEFORE INSERT OR UPDATE ON public.email_tasks FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_application_child_mutation();

ALTER TABLE public.application_deletion_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.application_deletion_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.application_deletion_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.application_deletion_requests, public.application_deletion_audit, public.application_deletion_attempts FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.request_application_deletion(uuid,uuid,text,text), public.decide_application_deletion(uuid,uuid,text,text), public.cancel_application_deletion(uuid,uuid,text), public.list_application_deletion_requests(uuid,text), public.execute_application_deletion(uuid,text), public.finalize_application_deletion(uuid,text,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_application_deletion(uuid,uuid,text,text), public.decide_application_deletion(uuid,uuid,text,text), public.cancel_application_deletion(uuid,uuid,text), public.list_application_deletion_requests(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.execute_application_deletion(uuid,text), public.finalize_application_deletion(uuid,text,jsonb) TO service_role;
