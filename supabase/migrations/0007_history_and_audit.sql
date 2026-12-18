-- XK Recruiter Dashboard
-- Migration 0007: history and audit
--
-- This migration intentionally contains only application status history,
-- assignment history, activity logs, and the trusted operations required to
-- write those records atomically. It does not add RLS policies, processing
-- jobs, integration writers, email tasks, authentication, or deactivation
-- workflows.

CREATE TABLE public.application_status_history (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  previous_status text,
  new_status text NOT NULL,
  changed_by uuid,
  change_reason text,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT application_status_history_pkey
    PRIMARY KEY (id),
  CONSTRAINT application_status_history_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT application_status_history_changed_by_fkey
    FOREIGN KEY (changed_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT application_status_history_previous_status_check
    CHECK (
      previous_status IS NULL
      OR previous_status IN (
        'new',
        'screening',
        'shortlisted',
        'interview_scheduled',
        'interviewed',
        'hired',
        'rejected',
        'on_hold',
        'withdrawn'
      )
    ),
  CONSTRAINT application_status_history_new_status_check
    CHECK (
      new_status IN (
        'new',
        'screening',
        'shortlisted',
        'interview_scheduled',
        'interviewed',
        'hired',
        'rejected',
        'on_hold',
        'withdrawn'
      )
    ),
  CONSTRAINT application_status_history_status_change_check
    CHECK (
      previous_status IS NULL
      OR previous_status <> new_status
    ),
  CONSTRAINT application_status_history_reason_check
    CHECK (
      change_reason IS NULL
      OR change_reason ~ '[^[:space:]]'
    )
);

CREATE UNIQUE INDEX application_status_history_initial_uq
  ON public.application_status_history (application_id)
  WHERE previous_status IS NULL;

CREATE INDEX application_status_history_application_created_at_idx
  ON public.application_status_history (application_id, created_at DESC);

CREATE INDEX application_status_history_changed_by_created_at_idx
  ON public.application_status_history (changed_by, created_at DESC);

CREATE INDEX application_status_history_new_status_created_at_idx
  ON public.application_status_history (new_status, created_at DESC);

CREATE TABLE public.assignment_history (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  application_id uuid NOT NULL,
  previous_recruiter_id uuid,
  new_recruiter_id uuid,
  changed_by uuid,
  reason text,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT assignment_history_pkey
    PRIMARY KEY (id),
  CONSTRAINT assignment_history_application_fkey
    FOREIGN KEY (application_id)
    REFERENCES public.applications (id)
    ON DELETE RESTRICT,
  CONSTRAINT assignment_history_previous_recruiter_fkey
    FOREIGN KEY (previous_recruiter_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT assignment_history_new_recruiter_fkey
    FOREIGN KEY (new_recruiter_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT assignment_history_changed_by_fkey
    FOREIGN KEY (changed_by)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT assignment_history_recruiter_present_check
    CHECK (
      previous_recruiter_id IS NOT NULL
      OR new_recruiter_id IS NOT NULL
    ),
  CONSTRAINT assignment_history_recruiter_change_check
    CHECK (
      previous_recruiter_id IS NULL
      OR new_recruiter_id IS NULL
      OR previous_recruiter_id <> new_recruiter_id
    ),
  CONSTRAINT assignment_history_reason_check
    CHECK (
      reason IS NULL
      OR reason ~ '[^[:space:]]'
    )
);

CREATE INDEX assignment_history_application_created_at_idx
  ON public.assignment_history (application_id, created_at DESC);

CREATE INDEX assignment_history_new_recruiter_created_at_idx
  ON public.assignment_history (new_recruiter_id, created_at DESC);

CREATE INDEX assignment_history_previous_recruiter_created_at_idx
  ON public.assignment_history (previous_recruiter_id, created_at DESC);

CREATE INDEX assignment_history_changed_by_created_at_idx
  ON public.assignment_history (changed_by, created_at DESC);

CREATE TABLE public.activity_logs (
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  actor_profile_id uuid,
  actor_type text NOT NULL,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id uuid NOT NULL,
  summary text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT activity_logs_pkey
    PRIMARY KEY (id),
  CONSTRAINT activity_logs_actor_profile_fkey
    FOREIGN KEY (actor_profile_id)
    REFERENCES public.profiles (id)
    ON DELETE RESTRICT,
  CONSTRAINT activity_logs_actor_type_check
    CHECK (actor_type IN ('user', 'system')),
  CONSTRAINT activity_logs_actor_shape_check
    CHECK (
      (actor_type = 'user' AND actor_profile_id IS NOT NULL)
      OR (actor_type = 'system' AND actor_profile_id IS NULL)
    ),
  CONSTRAINT activity_logs_action_check
    CHECK (
      action IN (
        'application_created',
        'application_status_changed',
        'application_assigned',
        'application_unassigned',
        'application_system_assigned',
        'application_system_unassigned'
      )
    ),
  CONSTRAINT activity_logs_metadata_object_check
    CHECK (pg_catalog.jsonb_typeof(metadata) = 'object'),
  CONSTRAINT activity_logs_summary_check
    CHECK (summary ~ '[^[:space:]]')
);

CREATE INDEX activity_logs_entity_created_at_idx
  ON public.activity_logs (entity_type, entity_id, created_at DESC);

CREATE INDEX activity_logs_actor_created_at_idx
  ON public.activity_logs (actor_profile_id, created_at DESC);

CREATE INDEX activity_logs_action_created_at_idx
  ON public.activity_logs (action, created_at DESC);

CREATE INDEX activity_logs_created_at_idx
  ON public.activity_logs (created_at DESC);

CREATE OR REPLACE FUNCTION public.history_audit_validate_metadata(
  p_action text,
  p_metadata jsonb
)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_key text;
  v_value jsonb;
  v_allowed_keys text[];
  v_key_count integer;
BEGIN
  IF p_metadata IS NULL
     OR pg_catalog.jsonb_typeof(p_metadata) <> 'object' THEN
    RAISE EXCEPTION 'Activity metadata must be a JSON object'
      USING ERRCODE = '22023';
  END IF;

  IF pg_catalog.octet_length(p_metadata::text) > 16384 THEN
    RAISE EXCEPTION 'Activity metadata exceeds the 16 KiB limit'
      USING ERRCODE = '22023';
  END IF;

  -- Walk every nested object and array even though the current action schemas
  -- are flat. This keeps the sensitive-key and structural limits defensive.
  PERFORM 1
    FROM (
      WITH RECURSIVE nodes(value, depth) AS (
        SELECT p_metadata, 0
        UNION ALL
        SELECT child.value, nodes.depth + 1
          FROM nodes
          CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
              WHEN pg_catalog.jsonb_typeof(nodes.value) = 'object'
                THEN pg_catalog.jsonb_path_query_array(nodes.value, '$.*')
              WHEN pg_catalog.jsonb_typeof(nodes.value) = 'array'
                THEN pg_catalog.jsonb_path_query_array(nodes.value, '$[*]')
              ELSE '[]'::jsonb
            END
          ) AS child(value)
      )
      SELECT value, depth
        FROM nodes
    ) AS walked
   WHERE walked.depth > 8
      OR (
        pg_catalog.jsonb_typeof(walked.value) = 'array'
        AND pg_catalog.jsonb_array_length(walked.value) > 64
      )
      OR (
        pg_catalog.jsonb_typeof(walked.value) = 'string'
        AND pg_catalog.char_length(walked.value #>> '{}') > 2048
      )
      OR EXISTS (
        SELECT 1
          FROM pg_catalog.jsonb_object_keys(
            CASE
              WHEN pg_catalog.jsonb_typeof(walked.value) = 'object'
                THEN walked.value
              ELSE '{}'::jsonb
            END
          ) AS object_keys(key)
         WHERE pg_catalog.char_length(object_keys.key) > 128
      )
   LIMIT 1;

  IF FOUND THEN
    RAISE EXCEPTION 'Activity metadata exceeds structural limits'
      USING ERRCODE = '22023';
  END IF;

  PERFORM 1
    FROM (
      WITH RECURSIVE nodes(value, depth) AS (
        SELECT p_metadata, 0
        UNION ALL
        SELECT child.value, nodes.depth + 1
          FROM nodes
          CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
              WHEN pg_catalog.jsonb_typeof(nodes.value) = 'object'
                THEN pg_catalog.jsonb_path_query_array(nodes.value, '$.*')
              WHEN pg_catalog.jsonb_typeof(nodes.value) = 'array'
                THEN pg_catalog.jsonb_path_query_array(nodes.value, '$[*]')
              ELSE '[]'::jsonb
            END
          ) AS child(value)
      )
      SELECT value
        FROM nodes
       WHERE pg_catalog.jsonb_typeof(value) = 'object'
    ) AS walked
    CROSS JOIN LATERAL pg_catalog.jsonb_object_keys(walked.value) AS object_keys(key)
   WHERE
     pg_catalog.regexp_replace(
           pg_catalog.lower(object_keys.key),
           '[^a-z0-9]',
           '',
           'g'
         ) IN (
           'password',
           'passwd',
           'passcode',
           'token',
           'accesstoken',
           'refreshtoken',
           'invitationtoken',
           'secret',
           'apikey',
           'credential',
           'authorization',
           'cookie',
           'signedurl',
           'presignedurl',
           'cvtext',
           'fullcv',
           'resumecontent',
           'extractedtext',
           'rawoutput'
         )
   LIMIT 1;

  IF FOUND THEN
    RAISE EXCEPTION 'Activity metadata contains a sensitive key'
      USING ERRCODE = '22023';
  END IF;

  IF p_action = 'application_created' THEN
    v_allowed_keys := ARRAY[
      'source',
      'submission_context',
      'initial_status',
      'initial_recruiter_id'
    ];
  ELSIF p_action = 'application_status_changed' THEN
    v_allowed_keys := ARRAY[
      'previous_status',
      'new_status',
      'withdrawal_reason_present'
    ];
  ELSIF p_action IN ('application_assigned', 'application_system_assigned') THEN
    v_allowed_keys := ARRAY[
      'previous_recruiter_id',
      'new_recruiter_id'
    ];
  ELSIF p_action IN ('application_unassigned', 'application_system_unassigned') THEN
    v_allowed_keys := ARRAY[
      'previous_recruiter_id',
      'new_recruiter_id'
    ];
  ELSE
    RAISE EXCEPTION 'Unsupported activity action: %', p_action
      USING ERRCODE = '22023';
  END IF;

  SELECT pg_catalog.count(*)
    INTO v_key_count
    FROM pg_catalog.jsonb_object_keys(p_metadata) AS keys(key)
   WHERE keys.key <> ALL (v_allowed_keys);

  IF v_key_count <> 0 THEN
    RAISE EXCEPTION 'Activity metadata contains an unexpected key'
      USING ERRCODE = '22023';
  END IF;

  SELECT pg_catalog.count(*)
    INTO v_key_count
    FROM pg_catalog.jsonb_object_keys(p_metadata) AS keys(key);

  IF p_action = 'application_created' THEN
    IF v_key_count <> 4
       OR NOT (p_metadata ? 'source')
       OR NOT (p_metadata ? 'submission_context')
       OR NOT (p_metadata ? 'initial_status')
       OR NOT (p_metadata ? 'initial_recruiter_id') THEN
      RAISE EXCEPTION 'Application-created metadata is missing a required key'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'source') <> 'string'
       OR (p_metadata->>'source') NOT IN (
         'website', 'linkedin', 'email', 'manual_entry', 'other'
       ) THEN
      RAISE EXCEPTION 'Application-created source is invalid'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'submission_context') <> 'string'
       OR (p_metadata->>'submission_context') NOT IN ('public', 'manual') THEN
      RAISE EXCEPTION 'Application-created submission context is invalid'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'initial_status') <> 'string'
       OR (p_metadata->>'initial_status') NOT IN (
         'new', 'screening', 'shortlisted', 'interview_scheduled',
         'interviewed', 'hired', 'rejected', 'on_hold', 'withdrawn'
       ) THEN
      RAISE EXCEPTION 'Application-created initial status is invalid'
        USING ERRCODE = '22023';
    END IF;

    v_value := p_metadata->'initial_recruiter_id';
    IF pg_catalog.jsonb_typeof(v_value) NOT IN ('null', 'string') THEN
      RAISE EXCEPTION 'Initial recruiter ID must be a UUID or null'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(v_value) = 'string'
       AND (v_value #>> '{}') !~
         '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
      RAISE EXCEPTION 'Initial recruiter ID must be a UUID or null'
        USING ERRCODE = '22023';
    END IF;
  ELSIF p_action = 'application_status_changed' THEN
    IF v_key_count <> 3
       OR NOT (p_metadata ? 'previous_status')
       OR NOT (p_metadata ? 'new_status')
       OR NOT (p_metadata ? 'withdrawal_reason_present') THEN
      RAISE EXCEPTION 'Status metadata is missing a required key'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'previous_status') <> 'string'
       OR (p_metadata->>'previous_status') NOT IN (
         'new', 'screening', 'shortlisted', 'interview_scheduled',
         'interviewed', 'hired', 'rejected', 'on_hold', 'withdrawn'
       ) THEN
      RAISE EXCEPTION 'Previous application status is invalid'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'new_status') <> 'string'
       OR (p_metadata->>'new_status') NOT IN (
         'new', 'screening', 'shortlisted', 'interview_scheduled',
         'interviewed', 'hired', 'rejected', 'on_hold', 'withdrawn'
       ) THEN
      RAISE EXCEPTION 'New application status is invalid'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(p_metadata->'withdrawal_reason_present') <> 'boolean' THEN
      RAISE EXCEPTION 'Withdrawal-reason-present must be boolean'
        USING ERRCODE = '22023';
    END IF;
  ELSIF p_action IN (
    'application_assigned',
    'application_unassigned',
    'application_system_assigned',
    'application_system_unassigned'
  ) THEN
    IF v_key_count <> 2
       OR NOT (p_metadata ? 'previous_recruiter_id')
       OR NOT (p_metadata ? 'new_recruiter_id') THEN
      RAISE EXCEPTION 'Assignment metadata is missing a required key'
        USING ERRCODE = '22023';
    END IF;

    v_value := p_metadata->'previous_recruiter_id';
    IF pg_catalog.jsonb_typeof(v_value) NOT IN ('null', 'string') THEN
      RAISE EXCEPTION 'Previous recruiter ID must be a UUID or null'
        USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.jsonb_typeof(v_value) = 'string'
       AND (v_value #>> '{}') !~
         '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
      RAISE EXCEPTION 'Previous recruiter ID must be a UUID or null'
        USING ERRCODE = '22023';
    END IF;

    v_value := p_metadata->'new_recruiter_id';
    IF p_action IN ('application_unassigned', 'application_system_unassigned') THEN
      IF pg_catalog.jsonb_typeof(v_value) <> 'null' THEN
        RAISE EXCEPTION 'Unassignment new recruiter ID must be null'
          USING ERRCODE = '22023';
      END IF;
    ELSE
      IF pg_catalog.jsonb_typeof(v_value) <> 'string'
         OR (v_value #>> '{}') !~
           '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'Assignment new recruiter ID must be a UUID'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.history_audit_validate_entity(
  p_entity_type text,
  p_entity_id uuid
)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF p_entity_id IS NULL THEN
    RAISE EXCEPTION 'Activity entity ID is required'
      USING ERRCODE = '22023';
  END IF;

  IF p_entity_type = 'agency_settings' THEN
    PERFORM 1 FROM public.agency_settings WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'profile' THEN
    PERFORM 1 FROM public.profiles WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'job' THEN
    PERFORM 1 FROM public.jobs WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'job_version' THEN
    PERFORM 1 FROM public.job_versions WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'job_criterion' THEN
    PERFORM 1 FROM public.job_criteria WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'job_question' THEN
    PERFORM 1 FROM public.job_questions WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'candidate' THEN
    PERFORM 1 FROM public.candidates WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'application' THEN
    PERFORM 1 FROM public.applications WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'cv_version' THEN
    PERFORM 1 FROM public.cv_versions WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'application_answer' THEN
    PERFORM 1 FROM public.application_answers WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'consent_record' THEN
    PERFORM 1 FROM public.consent_records WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'assessment' THEN
    PERFORM 1 FROM public.assessments WHERE id = p_entity_id FOR SHARE;
  ELSIF p_entity_type = 'assessment_override' THEN
    PERFORM 1 FROM public.assessment_overrides WHERE id = p_entity_id FOR SHARE;
  ELSE
    RAISE EXCEPTION 'Unsupported activity entity type: %', p_entity_type
      USING ERRCODE = '22023';
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Activity entity does not exist: % %',
      p_entity_type, p_entity_id
      USING ERRCODE = '23503';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.history_audit_insert_activity(
  p_actor_profile_id uuid,
  p_actor_type text,
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_summary text,
  p_metadata jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF p_actor_type NOT IN ('user', 'system') THEN
    RAISE EXCEPTION 'Only user and system activity actors are supported'
      USING ERRCODE = '42501';
  END IF;

  IF p_actor_type = 'user' THEN
    IF p_actor_profile_id IS NULL
       OR NOT EXISTS (
         SELECT 1
           FROM public.profiles AS p
          WHERE p.id = p_actor_profile_id
            AND p.is_active
       ) THEN
      RAISE EXCEPTION 'Activity user actor must be an active profile'
        USING ERRCODE = '42501';
    END IF;
  ELSIF p_actor_profile_id IS NOT NULL THEN
    RAISE EXCEPTION 'System activity cannot have a profile actor'
      USING ERRCODE = '22023';
  END IF;

  IF p_action NOT IN (
    'application_created',
    'application_status_changed',
    'application_assigned',
    'application_unassigned',
    'application_system_assigned',
    'application_system_unassigned'
  ) THEN
    RAISE EXCEPTION 'Unsupported activity action: %', p_action
      USING ERRCODE = '22023';
  END IF;

  IF p_action IN ('application_system_assigned', 'application_system_unassigned')
     AND p_actor_type <> 'system' THEN
    RAISE EXCEPTION 'System assignment actions require a system actor'
      USING ERRCODE = '42501';
  END IF;

  IF p_action IN ('application_status_changed', 'application_assigned', 'application_unassigned')
     AND p_actor_type <> 'user' THEN
    RAISE EXCEPTION 'Human application actions require a user actor'
      USING ERRCODE = '42501';
  END IF;

  IF p_action = 'application_created'
     AND p_actor_type NOT IN ('user', 'system') THEN
    RAISE EXCEPTION 'Application creation actor is invalid'
      USING ERRCODE = '42501';
  END IF;

  IF p_summary IS NULL OR p_summary !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Activity summary is required'
      USING ERRCODE = '22023';
  END IF;

  PERFORM public.history_audit_validate_metadata(p_action, p_metadata);

  IF p_entity_type <> 'application' THEN
    RAISE EXCEPTION 'Migration 0007 activity actions require an application entity'
      USING ERRCODE = '22023';
  END IF;

  IF p_action = 'application_created' THEN
    IF p_metadata->>'submission_context' = 'manual'
       AND (p_actor_type <> 'user' OR p_actor_profile_id IS NULL) THEN
      RAISE EXCEPTION 'Manual application creation requires a user actor profile'
        USING ERRCODE = '42501';
    END IF;

    IF p_metadata->>'submission_context' = 'public'
       AND (p_actor_type <> 'system' OR p_actor_profile_id IS NOT NULL) THEN
      RAISE EXCEPTION 'Public application creation requires a system actor without a profile'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  PERFORM public.history_audit_validate_entity(p_entity_type, p_entity_id);

  INSERT INTO public.activity_logs (
    actor_profile_id,
    actor_type,
    action,
    entity_type,
    entity_id,
    summary,
    metadata
  )
  VALUES (
    p_actor_profile_id,
    p_actor_type,
    p_action,
    p_entity_type,
    p_entity_id,
    p_summary,
    p_metadata
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.application_history_and_activity_after_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor_type text;
  v_activity_id uuid;
BEGIN
  v_actor_type := CASE
    WHEN NEW.created_by IS NULL THEN 'system'
    ELSE 'user'
  END;

  INSERT INTO public.application_status_history (
    application_id,
    previous_status,
    new_status,
    changed_by
  )
  VALUES (
    NEW.id,
    NULL,
    NEW.status,
    NEW.created_by
  );

  IF NEW.assigned_recruiter_id IS NOT NULL THEN
    INSERT INTO public.assignment_history (
      application_id,
      previous_recruiter_id,
      new_recruiter_id,
      changed_by
    )
    VALUES (
      NEW.id,
      NULL,
      NEW.assigned_recruiter_id,
      NEW.created_by
    );
  END IF;

  v_activity_id := public.history_audit_insert_activity(
    NEW.created_by,
    v_actor_type,
    'application_created',
    'application',
    NEW.id,
    'Application created',
    pg_catalog.jsonb_build_object(
      'source', NEW.source,
      'submission_context', CASE
        WHEN NEW.created_by IS NULL THEN 'public'
        ELSE 'manual'
      END,
      'initial_status', NEW.status,
      'initial_recruiter_id', NEW.assigned_recruiter_id
    )
  );

  RETURN NEW;
END;
$function$;

CREATE TRIGGER applications_history_and_activity_after_insert
  AFTER INSERT ON public.applications
  FOR EACH ROW
  EXECUTE FUNCTION public.application_history_and_activity_after_insert();

CREATE OR REPLACE FUNCTION public.history_audit_prevent_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  RAISE EXCEPTION 'History and audit records are append-only: %', OLD.id
    USING ERRCODE = '55000';
END;
$function$;

CREATE TRIGGER application_status_history_prevent_update
  BEFORE UPDATE ON public.application_status_history
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE TRIGGER application_status_history_prevent_delete
  BEFORE DELETE ON public.application_status_history
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE TRIGGER assignment_history_prevent_update
  BEFORE UPDATE ON public.assignment_history
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE TRIGGER assignment_history_prevent_delete
  BEFORE DELETE ON public.assignment_history
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE TRIGGER activity_logs_prevent_update
  BEFORE UPDATE ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE TRIGGER activity_logs_prevent_delete
  BEFORE DELETE ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.history_audit_prevent_change();

CREATE OR REPLACE FUNCTION public.change_application_status(
  p_application_id uuid,
  p_new_status text,
  p_changed_by uuid,
  p_change_reason text,
  p_withdrawal_reason text DEFAULT NULL
)
RETURNS TABLE (
  application_id uuid,
  changed boolean,
  previous_status text,
  current_status text,
  history_id uuid,
  activity_log_id uuid,
  withdrawal_reason text,
  withdrawn_at timestamptz,
  changed_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor_role text;
  v_actor_active boolean;
  v_application public.applications%ROWTYPE;
  v_history_id uuid;
  v_activity_id uuid;
  v_now timestamptz := pg_catalog.now();
BEGIN
  IF p_changed_by IS NULL THEN
    RAISE EXCEPTION 'A human actor is required for status changes'
      USING ERRCODE = '42501';
  END IF;

  IF p_new_status IS NULL
     OR p_new_status NOT IN (
       'new', 'screening', 'shortlisted', 'interview_scheduled',
       'interviewed', 'hired', 'rejected', 'on_hold', 'withdrawn'
     ) THEN
    RAISE EXCEPTION 'Application status is invalid'
      USING ERRCODE = '22023';
  END IF;

  IF p_withdrawal_reason IS NOT NULL AND p_new_status <> 'withdrawn' THEN
    RAISE EXCEPTION 'Withdrawal reason is valid only for withdrawn status'
      USING ERRCODE = '22023';
  END IF;

  IF p_change_reason IS NOT NULL AND p_change_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Change reason must contain non-whitespace content'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.role, p.is_active
    INTO v_actor_role, v_actor_active
    FROM public.profiles AS p
   WHERE p.id = p_changed_by
   FOR SHARE;

  IF NOT FOUND OR NOT v_actor_active
     OR v_actor_role NOT IN ('admin', 'recruiter') THEN
    RAISE EXCEPTION 'Status actor is not an active staff profile'
      USING ERRCODE = '42501';
  END IF;

  SELECT a.*
    INTO v_application
    FROM public.applications AS a
   WHERE a.id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  IF v_actor_role = 'recruiter'
     AND v_application.assigned_recruiter_id IS DISTINCT FROM p_changed_by THEN
    RAISE EXCEPTION 'Recruiter may update only an assigned application'
      USING ERRCODE = '42501';
  END IF;

  IF v_application.status = p_new_status THEN
    RETURN QUERY
    SELECT v_application.id,
           false,
           v_application.status,
           v_application.status,
           NULL::uuid,
           NULL::uuid,
           v_application.withdrawal_reason,
           v_application.withdrawn_at,
           v_application.updated_at;
    RETURN;
  END IF;

  UPDATE public.applications
     SET status = p_new_status,
         withdrawal_reason = CASE
           WHEN p_new_status = 'withdrawn' THEN p_withdrawal_reason
           ELSE NULL
         END,
         withdrawn_at = CASE
           WHEN p_new_status = 'withdrawn' THEN v_now
           ELSE NULL
         END
   WHERE id = v_application.id;

  INSERT INTO public.application_status_history (
    application_id,
    previous_status,
    new_status,
    changed_by,
    change_reason
  )
  VALUES (
    v_application.id,
    v_application.status,
    p_new_status,
    p_changed_by,
    p_change_reason
  )
  RETURNING id INTO v_history_id;

  v_activity_id := public.history_audit_insert_activity(
    p_changed_by,
    'user',
    'application_status_changed',
    'application',
    v_application.id,
    'Application status changed',
    pg_catalog.jsonb_build_object(
      'previous_status', v_application.status,
      'new_status', p_new_status,
      'withdrawal_reason_present', p_withdrawal_reason IS NOT NULL
    )
  );

  RETURN QUERY
  SELECT v_application.id,
         true,
         v_application.status,
         p_new_status,
         v_history_id,
         v_activity_id,
         CASE WHEN p_new_status = 'withdrawn' THEN p_withdrawal_reason ELSE NULL END,
         CASE WHEN p_new_status = 'withdrawn' THEN v_now ELSE NULL END,
         v_now;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assign_application(
  p_application_id uuid,
  p_new_recruiter_id uuid,
  p_changed_by uuid,
  p_reason text
)
RETURNS TABLE (
  application_id uuid,
  changed boolean,
  previous_recruiter_id uuid,
  new_recruiter_id uuid,
  history_id uuid,
  activity_log_id uuid,
  changed_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_initial_old_id uuid;
  v_current_old_id uuid;
  v_profile_ids uuid[];
  v_profile public.profiles%ROWTYPE;
  v_actor_role text;
  v_actor_active boolean;
  v_application public.applications%ROWTYPE;
  v_history_id uuid;
  v_activity_id uuid;
  v_now timestamptz := pg_catalog.now();
BEGIN
  IF p_changed_by IS NULL THEN
    RAISE EXCEPTION 'Administrator actor is required for assignment changes'
      USING ERRCODE = '42501';
  END IF;

  IF p_reason IS NOT NULL AND p_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Assignment reason must contain non-whitespace content'
      USING ERRCODE = '22023';
  END IF;

  SELECT a.assigned_recruiter_id
    INTO v_initial_old_id
    FROM public.applications AS a
   WHERE a.id = p_application_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  v_profile_ids := ARRAY[p_changed_by, v_initial_old_id, p_new_recruiter_id];

  FOR v_profile IN
    SELECT p.*
      FROM public.profiles AS p
     WHERE p.id = ANY(v_profile_ids)
     ORDER BY p.id
     FOR SHARE
  LOOP
    NULL;
  END LOOP;

  SELECT p.role, p.is_active
    INTO v_actor_role, v_actor_active
    FROM public.profiles AS p
   WHERE p.id = p_changed_by;

  IF NOT FOUND OR NOT v_actor_active OR v_actor_role <> 'admin' THEN
    RAISE EXCEPTION 'Only an active administrator may assign applications'
      USING ERRCODE = '42501';
  END IF;

  IF p_new_recruiter_id IS NOT NULL
     AND NOT EXISTS (
       SELECT 1
         FROM public.profiles AS p
        WHERE p.id = p_new_recruiter_id
          AND p.role = 'recruiter'
          AND p.is_active
     ) THEN
    RAISE EXCEPTION 'Assignment target must be an active recruiter'
      USING ERRCODE = '42501';
  END IF;

  SELECT a.*
    INTO v_application
    FROM public.applications AS a
   WHERE a.id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  v_current_old_id := v_application.assigned_recruiter_id;
  IF v_current_old_id IS DISTINCT FROM v_initial_old_id THEN
    RAISE EXCEPTION 'Application assignment changed during lock acquisition; retry'
      USING ERRCODE = '40001';
  END IF;

  IF v_current_old_id IS NOT DISTINCT FROM p_new_recruiter_id THEN
    RETURN QUERY
    SELECT v_application.id,
           false,
           v_current_old_id,
           v_current_old_id,
           NULL::uuid,
           NULL::uuid,
           v_application.updated_at;
    RETURN;
  END IF;

  UPDATE public.applications
     SET assigned_recruiter_id = p_new_recruiter_id
   WHERE id = v_application.id;

  INSERT INTO public.assignment_history (
    application_id,
    previous_recruiter_id,
    new_recruiter_id,
    changed_by,
    reason
  )
  VALUES (
    v_application.id,
    v_current_old_id,
    p_new_recruiter_id,
    p_changed_by,
    p_reason
  )
  RETURNING id INTO v_history_id;

  v_activity_id := public.history_audit_insert_activity(
    p_changed_by,
    'user',
    CASE WHEN p_new_recruiter_id IS NULL
      THEN 'application_unassigned'
      ELSE 'application_assigned'
    END,
    'application',
    v_application.id,
    'Application assignment changed',
    pg_catalog.jsonb_build_object(
      'previous_recruiter_id', v_current_old_id,
      'new_recruiter_id', p_new_recruiter_id
    )
  );

  RETURN QUERY
  SELECT v_application.id,
         true,
         v_current_old_id,
         p_new_recruiter_id,
         v_history_id,
         v_activity_id,
         v_now;
END;
$function$;

CREATE OR REPLACE FUNCTION public.system_assign_application(
  p_application_id uuid,
  p_new_recruiter_id uuid,
  p_reason text
)
RETURNS TABLE (
  application_id uuid,
  changed boolean,
  previous_recruiter_id uuid,
  new_recruiter_id uuid,
  history_id uuid,
  activity_log_id uuid,
  changed_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_initial_old_id uuid;
  v_current_old_id uuid;
  v_profile_ids uuid[];
  v_profile public.profiles%ROWTYPE;
  v_application public.applications%ROWTYPE;
  v_history_id uuid;
  v_activity_id uuid;
  v_now timestamptz := pg_catalog.now();
BEGIN
  IF p_reason IS NOT NULL AND p_reason !~ '[^[:space:]]' THEN
    RAISE EXCEPTION 'Assignment reason must contain non-whitespace content'
      USING ERRCODE = '22023';
  END IF;

  SELECT a.assigned_recruiter_id
    INTO v_initial_old_id
    FROM public.applications AS a
   WHERE a.id = p_application_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  v_profile_ids := ARRAY[v_initial_old_id, p_new_recruiter_id];

  FOR v_profile IN
    SELECT p.*
      FROM public.profiles AS p
     WHERE p.id = ANY(v_profile_ids)
     ORDER BY p.id
     FOR SHARE
  LOOP
    NULL;
  END LOOP;

  IF p_new_recruiter_id IS NOT NULL
     AND NOT EXISTS (
       SELECT 1
         FROM public.profiles AS p
        WHERE p.id = p_new_recruiter_id
          AND p.role = 'recruiter'
          AND p.is_active
     ) THEN
    RAISE EXCEPTION 'Assignment target must be an active recruiter'
      USING ERRCODE = '42501';
  END IF;

  SELECT a.*
    INTO v_application
    FROM public.applications AS a
   WHERE a.id = p_application_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Application does not exist: %', p_application_id
      USING ERRCODE = '23503';
  END IF;

  v_current_old_id := v_application.assigned_recruiter_id;
  IF v_current_old_id IS DISTINCT FROM v_initial_old_id THEN
    RAISE EXCEPTION 'Application assignment changed during lock acquisition; retry'
      USING ERRCODE = '40001';
  END IF;

  IF v_current_old_id IS NOT DISTINCT FROM p_new_recruiter_id THEN
    RETURN QUERY
    SELECT v_application.id,
           false,
           v_current_old_id,
           v_current_old_id,
           NULL::uuid,
           NULL::uuid,
           v_application.updated_at;
    RETURN;
  END IF;

  UPDATE public.applications
     SET assigned_recruiter_id = p_new_recruiter_id
   WHERE id = v_application.id;

  INSERT INTO public.assignment_history (
    application_id,
    previous_recruiter_id,
    new_recruiter_id,
    changed_by,
    reason
  )
  VALUES (
    v_application.id,
    v_current_old_id,
    p_new_recruiter_id,
    NULL,
    p_reason
  )
  RETURNING id INTO v_history_id;

  v_activity_id := public.history_audit_insert_activity(
    NULL,
    'system',
    CASE WHEN p_new_recruiter_id IS NULL
      THEN 'application_system_unassigned'
      ELSE 'application_system_assigned'
    END,
    'application',
    v_application.id,
    'System application assignment changed',
    pg_catalog.jsonb_build_object(
      'previous_recruiter_id', v_current_old_id,
      'new_recruiter_id', p_new_recruiter_id
    )
  );

  RETURN QUERY
  SELECT v_application.id,
         true,
         v_current_old_id,
         p_new_recruiter_id,
         v_history_id,
         v_activity_id,
         v_now;
END;
$function$;

-- Tables are accessed through trusted operations and internal triggers only.
REVOKE ALL ON TABLE public.application_status_history FROM PUBLIC;
REVOKE ALL ON TABLE public.application_status_history FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.assignment_history FROM PUBLIC;
REVOKE ALL ON TABLE public.assignment_history FROM anon, authenticated, service_role;
REVOKE ALL ON TABLE public.activity_logs FROM PUBLIC;
REVOKE ALL ON TABLE public.activity_logs FROM anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.history_audit_validate_metadata(text, jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.history_audit_validate_entity(text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.history_audit_insert_activity(
  uuid, text, text, text, uuid, text, jsonb
)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.application_history_and_activity_after_insert()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.history_audit_prevent_change()
  FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.change_application_status(
  uuid, text, uuid, text, text
)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.change_application_status(
  uuid, text, uuid, text, text
)
  TO service_role;

REVOKE ALL ON FUNCTION public.assign_application(uuid, uuid, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assign_application(uuid, uuid, uuid, text)
  TO service_role;

REVOKE ALL ON FUNCTION public.system_assign_application(uuid, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.system_assign_application(uuid, uuid, text)
  TO service_role;
