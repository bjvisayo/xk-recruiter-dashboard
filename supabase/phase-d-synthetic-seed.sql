-- PHASE D SYNTHETIC DATA SEED
-- NOT EXECUTED
--
-- No completed assessments or overrides are created.
-- History/activity rows are created only by existing triggers/RPCs.

BEGIN;

DO $seed$
DECLARE
  v_admin_id uuid;
  v_recruiter_one_id uuid;
  v_recruiter_two_id uuid;
  v_count integer;

  v_job_id uuid;
  v_job_version_id uuid;
  v_criterion_id uuid;
  v_application_one_id uuid;
  v_application_two_id uuid;
  v_cv_one_id uuid;
  v_cv_two_id uuid;
  v_assessment_one_id uuid;
  v_assessment_two_id uuid;

  v_application_ref text;
  v_outcome text;
  v_status text;
  v_existing_status text;
  v_job_status text;
  v_current_job_version_id uuid;
  v_published_at timestamptz;

  v_job_title constant text :=
    'Synthetic Phase D QA Job [PHASE-D-SYNTHETIC-V1]';

  v_version_marker constant text :=
    'PHASE-D-SYNTHETIC-V1';

  v_candidate_one_email constant text :=
    'phase-d.synthetic.candidate-one@example.test';

  v_candidate_two_email constant text :=
    'phase-d.synthetic.candidate-two@example.test';

  v_application_one_marker constant text :=
    'PHASE-D-SYNTHETIC-APPLICATION-ONE-V1';

  v_application_two_marker constant text :=
    'PHASE-D-SYNTHETIC-APPLICATION-TWO-V1';

  v_assessment_provider constant text :=
    'synthetic-phase-d-provider-v1';

  v_assessment_model constant text :=
    'synthetic-phase-d-model-v1';

  v_prompt_version constant text :=
    'synthetic-phase-d-prompt-v1';

  v_output_schema_version constant text :=
    'synthetic-phase-d-schema-v1';
BEGIN
  /*
    Recruiter One and Recruiter Two are run-local labels based on active
    recruiter UUID ordering. They are not permanent recruiter identities.
  */
  SELECT count(*)
    INTO v_count
    FROM public.profiles
   WHERE role = 'admin'
     AND is_active IS TRUE;

  IF v_count <> 1 THEN
    RAISE EXCEPTION
      'Expected exactly one active administrator profile; found %',
      v_count;
  END IF;

  SELECT id
    INTO v_admin_id
    FROM public.profiles
   WHERE role = 'admin'
     AND is_active IS TRUE
   LIMIT 1;

  SELECT count(*)
    INTO v_count
    FROM public.profiles
   WHERE role = 'recruiter'
     AND is_active IS TRUE;

  IF v_count <> 2 THEN
    RAISE EXCEPTION
      'Expected exactly two active recruiter profiles; found %',
      v_count;
  END IF;

  SELECT id
    INTO v_recruiter_one_id
    FROM public.profiles
   WHERE role = 'recruiter'
     AND is_active IS TRUE
   ORDER BY id
   OFFSET 0
   LIMIT 1;

  SELECT id
    INTO v_recruiter_two_id
    FROM public.profiles
   WHERE role = 'recruiter'
     AND is_active IS TRUE
   ORDER BY id
   OFFSET 1
   LIMIT 1;

  /*
    1. Create or reuse the synthetic parent job.
  */
  SELECT count(*)
    INTO v_count
    FROM public.jobs
   WHERE title = v_job_title
     AND created_by = v_admin_id;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic jobs were found';
  ELSIF v_count = 0 THEN
    INSERT INTO public.jobs (
      title,
      department,
      location,
      employment_type,
      created_by
    )
    VALUES (
      v_job_title,
      'Synthetic QA',
      'Synthetic Test Location',
      'Full-time',
      v_admin_id
    )
    RETURNING id INTO v_job_id;
  ELSE
    SELECT id
      INTO v_job_id
      FROM public.jobs
     WHERE title = v_job_title
       AND created_by = v_admin_id;
  END IF;

  /*
    Verify parent-job fields before reuse.
  */
  IF NOT EXISTS (
    SELECT 1
      FROM public.jobs
     WHERE id = v_job_id
       AND title = v_job_title
       AND department = 'Synthetic QA'
       AND location = 'Synthetic Test Location'
       AND employment_type = 'Full-time'
       AND created_by = v_admin_id
  ) THEN
    RAISE EXCEPTION
      'Synthetic parent job does not match the expected definition';
  END IF;

  /*
    2. Create or reuse job version one.
  */
  SELECT count(*)
    INTO v_count
    FROM public.job_versions
   WHERE job_id = v_job_id
     AND version_number = 1;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple version-one rows were found';
  ELSIF v_count = 0 THEN
    INSERT INTO public.job_versions (
      job_id,
      version_number,
      title,
      department,
      location,
      employment_type,
      description,
      responsibilities,
      requirements,
      assessment_instructions,
      threshold_shortlist_min,
      threshold_maybe_min,
      min_evidence_coverage_percent,
      change_summary
    )
    VALUES (
      v_job_id,
      1,
      v_job_title,
      'Synthetic QA',
      'Synthetic Test Location',
      'Full-time',
      'Synthetic job description for Phase D dashboard testing.',
      NULL,
      'Synthetic QA experience and software engineering fundamentals.',
      NULL,
      75,
      45,
      70,
      v_version_marker
    )
    RETURNING id INTO v_job_version_id;
  ELSE
    SELECT id
      INTO v_job_version_id
      FROM public.job_versions
     WHERE job_id = v_job_id
       AND version_number = 1;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.job_versions
     WHERE id = v_job_version_id
       AND job_id = v_job_id
       AND version_number = 1
       AND title = v_job_title
       AND department = 'Synthetic QA'
       AND location = 'Synthetic Test Location'
       AND employment_type = 'Full-time'
       AND description =
         'Synthetic job description for Phase D dashboard testing.'
       AND responsibilities IS NULL
       AND requirements =
         'Synthetic QA experience and software engineering fundamentals.'
       AND assessment_instructions IS NULL
       AND threshold_shortlist_min = 75
       AND threshold_maybe_min = 45
       AND min_evidence_coverage_percent = 70
       AND change_summary = v_version_marker
  ) THEN
    RAISE EXCEPTION
      'Synthetic job version does not match the expected definition';
  END IF;

  /*
    3. Create or reuse synthetic_core.
  */
  SELECT count(*)
    INTO v_count
    FROM public.job_criteria
   WHERE job_version_id = v_job_version_id
     AND criterion_key = 'synthetic_core';

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic_core criteria were found';
  ELSIF v_count = 0 THEN
    SELECT published_at
      INTO v_published_at
      FROM public.job_versions
     WHERE id = v_job_version_id;

    IF v_published_at IS NOT NULL THEN
      RAISE EXCEPTION
        'Published synthetic version is missing synthetic_core';
    END IF;

    INSERT INTO public.job_criteria (
      job_version_id,
      criterion_key,
      label,
      description,
      weight,
      sort_order,
      is_required
    )
    VALUES (
      v_job_version_id,
      'synthetic_core',
      'Synthetic core capability',
      'Synthetic criterion used only for controlled dashboard testing.',
      1.000,
      0,
      true
    )
    RETURNING id INTO v_criterion_id;
  ELSE
    SELECT id
      INTO v_criterion_id
      FROM public.job_criteria
     WHERE job_version_id = v_job_version_id
       AND criterion_key = 'synthetic_core';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.job_criteria
     WHERE id = v_criterion_id
       AND job_version_id = v_job_version_id
       AND criterion_key = 'synthetic_core'
       AND label = 'Synthetic core capability'
       AND description =
         'Synthetic criterion used only for controlled dashboard testing.'
       AND weight = 1.000
       AND sort_order = 0
       AND is_required IS TRUE
  ) THEN
    RAISE EXCEPTION
      'Synthetic_core criterion does not match the expected definition';
  END IF;

  /*
    4. Publish through the existing RPC.
  */
  SELECT status, current_job_version_id
    INTO v_job_status, v_current_job_version_id
    FROM public.jobs
   WHERE id = v_job_id;

  SELECT published_at
    INTO v_published_at
    FROM public.job_versions
   WHERE id = v_job_version_id;

  IF v_published_at IS NULL THEN
    IF v_job_status NOT IN ('draft', 'published', 'paused') THEN
      RAISE EXCEPTION
        'Synthetic job cannot be published from state: %',
        v_job_status;
    END IF;

    PERFORM public.publish_job_version(
      v_job_version_id,
      v_admin_id
    );
  ELSIF v_job_status IS DISTINCT FROM 'published'
     OR v_current_job_version_id IS DISTINCT FROM v_job_version_id THEN
    RAISE EXCEPTION
      'Synthetic job/version publication state is inconsistent';
  END IF;

  /*
    5. Create or reuse Application One.
  */
  SELECT count(*)
    INTO v_count
    FROM public.applications AS a
    JOIN public.candidates AS c
      ON c.id = a.candidate_id
   WHERE a.job_id = v_job_id
     AND c.email = v_candidate_one_email;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic Application One rows were found';
  ELSIF v_count = 0 THEN
    SELECT outcome, application_id, application_ref
      INTO v_outcome, v_application_one_id, v_application_ref
      FROM public.create_application(
        'manual',
        'Synthetic',
        'Candidate One',
        v_candidate_one_email,
        v_job_id,
        v_job_version_id,
        'manual_entry',
        v_application_one_marker,
        NULL,
        'Synthetic Test Location',
        NULL,
        NULL,
        'Synthetic candidate record one for Phase D testing.',
        v_admin_id
      );

    IF v_outcome IS DISTINCT FROM 'created'
       OR v_application_one_id IS NULL
       OR v_application_ref IS NULL THEN
      RAISE EXCEPTION
        'Synthetic Application One creation failed; returned outcome: %',
        COALESCE(v_outcome, '<null>');
    END IF;
  ELSE
    SELECT a.id
      INTO v_application_one_id
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE a.job_id = v_job_id
       AND c.email = v_candidate_one_email;
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE c.email = v_candidate_one_email
       AND a.job_id <> v_job_id
  ) THEN
    RAISE EXCEPTION
      'Synthetic Candidate One is shared unexpectedly';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE a.id = v_application_one_id
       AND c.first_name = 'Synthetic'
       AND c.last_name = 'Candidate One'
       AND c.email = v_candidate_one_email
       AND a.job_id = v_job_id
       AND a.applied_job_version_id = v_job_version_id
       AND a.source = 'manual_entry'
       AND a.source_details = v_application_one_marker
       AND a.created_by = v_admin_id
       AND a.status = 'new'
       AND a.is_archived IS FALSE
       AND a.withdrawal_reason IS NULL
       AND a.withdrawn_at IS NULL
  ) THEN
    RAISE EXCEPTION
      'Synthetic Application One does not match the expected definition';
  END IF;

  /*
    6. Create or reuse Application Two.
  */
  SELECT count(*)
    INTO v_count
    FROM public.applications AS a
    JOIN public.candidates AS c
      ON c.id = a.candidate_id
   WHERE a.job_id = v_job_id
     AND c.email = v_candidate_two_email;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic Application Two rows were found';
  ELSIF v_count = 0 THEN
    SELECT outcome, application_id, application_ref
      INTO v_outcome, v_application_two_id, v_application_ref
      FROM public.create_application(
        'manual',
        'Synthetic',
        'Candidate Two',
        v_candidate_two_email,
        v_job_id,
        v_job_version_id,
        'manual_entry',
        v_application_two_marker,
        NULL,
        'Synthetic Test Location',
        NULL,
        NULL,
        'Synthetic candidate record two for Phase D testing.',
        v_admin_id
      );

    IF v_outcome IS DISTINCT FROM 'created'
       OR v_application_two_id IS NULL
       OR v_application_ref IS NULL THEN
      RAISE EXCEPTION
        'Synthetic Application Two creation failed; returned outcome: %',
        COALESCE(v_outcome, '<null>');
    END IF;
  ELSE
    SELECT a.id
      INTO v_application_two_id
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE a.job_id = v_job_id
       AND c.email = v_candidate_two_email;
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE c.email = v_candidate_two_email
       AND a.job_id <> v_job_id
  ) THEN
    RAISE EXCEPTION
      'Synthetic Candidate Two is shared unexpectedly';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.applications AS a
      JOIN public.candidates AS c
        ON c.id = a.candidate_id
     WHERE a.id = v_application_two_id
       AND c.first_name = 'Synthetic'
       AND c.last_name = 'Candidate Two'
       AND c.email = v_candidate_two_email
       AND a.job_id = v_job_id
       AND a.applied_job_version_id = v_job_version_id
       AND a.source = 'manual_entry'
       AND a.source_details = v_application_two_marker
       AND a.created_by = v_admin_id
       AND a.status = 'new'
       AND a.is_archived IS FALSE
       AND a.withdrawal_reason IS NULL
       AND a.withdrawn_at IS NULL
  ) THEN
    RAISE EXCEPTION
      'Synthetic Application Two does not match the expected definition';
  END IF;

  /*
    7. Assign through the existing RPCs.
  */
  IF EXISTS (
    SELECT 1
      FROM public.applications
     WHERE id = v_application_one_id
       AND assigned_recruiter_id IS DISTINCT FROM v_recruiter_one_id
  ) THEN
    PERFORM public.assign_application(
      v_application_one_id,
      v_recruiter_one_id,
      v_admin_id,
      'PHASE-D-SYNTHETIC-ASSIGNMENT-ONE-V1'
    );
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.applications
     WHERE id = v_application_two_id
       AND assigned_recruiter_id IS DISTINCT FROM v_recruiter_two_id
  ) THEN
    PERFORM public.assign_application(
      v_application_two_id,
      v_recruiter_two_id,
      v_admin_id,
      'PHASE-D-SYNTHETIC-ASSIGNMENT-TWO-V1'
    );
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.applications
     WHERE id = v_application_one_id
       AND assigned_recruiter_id = v_recruiter_one_id
  ) THEN
    RAISE EXCEPTION
      'Application One assignment verification failed';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.applications
     WHERE id = v_application_two_id
       AND assigned_recruiter_id = v_recruiter_two_id
  ) THEN
    RAISE EXCEPTION
      'Application Two assignment verification failed';
  END IF;

  /*
    8. Create or reuse CV version one.
  */
  SELECT count(*)
    INTO v_count
    FROM public.cv_versions
   WHERE application_id = v_application_one_id
     AND version_number = 1;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple CV version-one rows were found for Application One';
  ELSIF v_count = 0 THEN
    INSERT INTO public.cv_versions (
      application_id,
      version_number,
      storage_path,
      original_filename,
      mime_type,
      file_size_bytes,
      sha256_hash,
      is_current,
      extraction_status,
      extracted_text,
      uploaded_by
    )
    VALUES (
      v_application_one_id,
      1,
      'synthetic/phase-d/candidate-one.pdf',
      'synthetic-phase-d-candidate-one.pdf',
      'application/pdf',
      1,
      repeat('0', 64),
      true,
      'completed',
      'Synthetic extracted CV text for candidate one.',
      v_admin_id
    )
    RETURNING id INTO v_cv_one_id;
  ELSE
    SELECT id
      INTO v_cv_one_id
      FROM public.cv_versions
     WHERE application_id = v_application_one_id
       AND version_number = 1;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.cv_versions
     WHERE id = v_cv_one_id
       AND application_id = v_application_one_id
       AND version_number = 1
       AND storage_path = 'synthetic/phase-d/candidate-one.pdf'
       AND original_filename = 'synthetic-phase-d-candidate-one.pdf'
       AND mime_type = 'application/pdf'
       AND file_size_bytes = 1
       AND sha256_hash = repeat('0', 64)
       AND is_current IS TRUE
       AND extraction_status = 'completed'
       AND extracted_text =
         'Synthetic extracted CV text for candidate one.'
       AND uploaded_by = v_admin_id
  ) THEN
    RAISE EXCEPTION
      'Application One CV does not match the expected definition';
  END IF;

  /*
    9. Create or reuse CV version two.
  */
  SELECT count(*)
    INTO v_count
    FROM public.cv_versions
   WHERE application_id = v_application_two_id
     AND version_number = 1;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple CV version-one rows were found for Application Two';
  ELSIF v_count = 0 THEN
    INSERT INTO public.cv_versions (
      application_id,
      version_number,
      storage_path,
      original_filename,
      mime_type,
      file_size_bytes,
      sha256_hash,
      is_current,
      extraction_status,
      extracted_text,
      uploaded_by
    )
    VALUES (
      v_application_two_id,
      1,
      'synthetic/phase-d/candidate-two.pdf',
      'synthetic-phase-d-candidate-two.pdf',
      'application/pdf',
      1,
      repeat('1', 64),
      true,
      'completed',
      'Synthetic extracted CV text for candidate two.',
      v_admin_id
    )
    RETURNING id INTO v_cv_two_id;
  ELSE
    SELECT id
      INTO v_cv_two_id
      FROM public.cv_versions
     WHERE application_id = v_application_two_id
       AND version_number = 1;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.cv_versions
     WHERE id = v_cv_two_id
       AND application_id = v_application_two_id
       AND version_number = 1
       AND storage_path = 'synthetic/phase-d/candidate-two.pdf'
       AND original_filename = 'synthetic-phase-d-candidate-two.pdf'
       AND mime_type = 'application/pdf'
       AND file_size_bytes = 1
       AND sha256_hash = repeat('1', 64)
       AND is_current IS TRUE
       AND extraction_status = 'completed'
       AND extracted_text =
         'Synthetic extracted CV text for candidate two.'
       AND uploaded_by = v_admin_id
  ) THEN
    RAISE EXCEPTION
      'Application Two CV does not match the expected definition';
  END IF;

  /*
    10. Create or reuse assessment one.

    The migration explicitly permits:
      queued -> needs_manual_review
      processing -> needs_manual_review

    Existing needs_manual_review rows are reused without transition.
  */
  SELECT count(*)
    INTO v_count
    FROM public.assessments
   WHERE application_id = v_application_one_id
     AND provider = v_assessment_provider
     AND model_name = v_assessment_model
     AND prompt_version = v_prompt_version
     AND output_schema_version = v_output_schema_version;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic assessments were found for Application One';
  ELSIF v_count = 0 THEN
    SELECT result.id, result.status
      INTO v_assessment_one_id, v_existing_status
      FROM public.create_assessment(
        v_application_one_id,
        v_cv_one_id,
        v_assessment_provider,
        v_assessment_model,
        v_prompt_version,
        v_output_schema_version,
        v_admin_id
      ) AS result;
  ELSE
    SELECT id, status
      INTO v_assessment_one_id, v_existing_status
      FROM public.assessments
     WHERE application_id = v_application_one_id
       AND provider = v_assessment_provider
       AND model_name = v_assessment_model
       AND prompt_version = v_prompt_version
       AND output_schema_version = v_output_schema_version;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.assessments
     WHERE id = v_assessment_one_id
       AND application_id = v_application_one_id
       AND cv_version_id = v_cv_one_id
       AND job_version_id = v_job_version_id
       AND provider = v_assessment_provider
       AND model_name = v_assessment_model
       AND prompt_version = v_prompt_version
       AND output_schema_version = v_output_schema_version
       AND status IN ('queued', 'processing', 'needs_manual_review')
  ) THEN
    RAISE EXCEPTION
      'Application One assessment has unexpected relationships or status';
  END IF;

  SELECT status
    INTO v_existing_status
    FROM public.assessments
   WHERE id = v_assessment_one_id;

  IF v_existing_status IN ('queued', 'processing') THEN
    SELECT result.status
      INTO v_status
      FROM public.transition_assessment(
        v_assessment_one_id,
        'needs_manual_review',
        'synthetic_phase_d_manual_review',
        'Synthetic Phase D assessment requires manual review'
      ) AS result;
  ELSIF v_existing_status <> 'needs_manual_review' THEN
    RAISE EXCEPTION
      'Application One assessment has unsupported status: %',
      v_existing_status;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.assessments
     WHERE id = v_assessment_one_id
       AND status = 'needs_manual_review'
       AND requires_human_review IS TRUE
       AND completed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION
      'Application One assessment did not reach needs_manual_review';
  END IF;

  /*
    11. Create or reuse assessment two.
  */
  SELECT count(*)
    INTO v_count
    FROM public.assessments
   WHERE application_id = v_application_two_id
     AND provider = v_assessment_provider
     AND model_name = v_assessment_model
     AND prompt_version = v_prompt_version
     AND output_schema_version = v_output_schema_version;

  IF v_count > 1 THEN
    RAISE EXCEPTION
      'Multiple synthetic assessments were found for Application Two';
  ELSIF v_count = 0 THEN
    SELECT result.id, result.status
      INTO v_assessment_two_id, v_existing_status
      FROM public.create_assessment(
        v_application_two_id,
        v_cv_two_id,
        v_assessment_provider,
        v_assessment_model,
        v_prompt_version,
        v_output_schema_version,
        v_admin_id
      ) AS result;
  ELSE
    SELECT id, status
      INTO v_assessment_two_id, v_existing_status
      FROM public.assessments
     WHERE application_id = v_application_two_id
       AND provider = v_assessment_provider
       AND model_name = v_assessment_model
       AND prompt_version = v_prompt_version
       AND output_schema_version = v_output_schema_version;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.assessments
     WHERE id = v_assessment_two_id
       AND application_id = v_application_two_id
       AND cv_version_id = v_cv_two_id
       AND job_version_id = v_job_version_id
       AND provider = v_assessment_provider
       AND model_name = v_assessment_model
       AND prompt_version = v_prompt_version
       AND output_schema_version = v_output_schema_version
       AND status IN ('queued', 'processing', 'needs_manual_review')
  ) THEN
    RAISE EXCEPTION
      'Application Two assessment has unexpected relationships or status';
  END IF;

  SELECT status
    INTO v_existing_status
    FROM public.assessments
   WHERE id = v_assessment_two_id;

  IF v_existing_status IN ('queued', 'processing') THEN
    SELECT result.status
      INTO v_status
      FROM public.transition_assessment(
        v_assessment_two_id,
        'needs_manual_review',
        'synthetic_phase_d_manual_review',
        'Synthetic Phase D assessment requires manual review'
      ) AS result;
  ELSIF v_existing_status <> 'needs_manual_review' THEN
    RAISE EXCEPTION
      'Application Two assessment has unsupported status: %',
      v_existing_status;
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.assessments
     WHERE id = v_assessment_two_id
       AND status = 'needs_manual_review'
       AND requires_human_review IS TRUE
       AND completed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION
      'Application Two assessment did not reach needs_manual_review';
  END IF;

  /*
    No persist_assessment_result call.
    No assessment override creation.
  */
END;
$seed$;

COMMIT;

-- ============================================================
-- Verification queries
-- Recruiter labels are run-local aliases based on UUID ordering.
-- They are not permanent recruiter identities.
-- ============================================================

SELECT
  j.job_ref,
  j.title,
  j.status AS job_status,
  jv.version_number,
  (jv.published_at IS NOT NULL) AS version_is_published,
  (j.current_job_version_id = jv.id) AS is_current_version,
  jc.criterion_key
FROM public.jobs AS j
JOIN public.job_versions AS jv
  ON jv.job_id = j.id
LEFT JOIN public.job_criteria AS jc
  ON jc.job_version_id = jv.id
 AND jc.criterion_key = 'synthetic_core'
WHERE j.title = 'Synthetic Phase D QA Job [PHASE-D-SYNTHETIC-V1]'
ORDER BY j.job_ref, jv.version_number;

WITH ranked_recruiters AS (
  SELECT
    id,
    'Run-local Recruiter ' ||
      row_number() OVER (ORDER BY id)::text AS recruiter_label
  FROM public.profiles
  WHERE role = 'recruiter'
    AND is_active IS TRUE
)
SELECT
  a.application_ref,
  c.first_name,
  c.last_name,
  a.status,
  a.source,
  rr.recruiter_label AS assigned_recruiter
FROM public.applications AS a
JOIN public.candidates AS c
  ON c.id = a.candidate_id
LEFT JOIN ranked_recruiters AS rr
  ON rr.id = a.assigned_recruiter_id
WHERE c.email IN (
  'phase-d.synthetic.candidate-one@example.test',
  'phase-d.synthetic.candidate-two@example.test'
)
ORDER BY c.email;

SELECT
  a.application_ref,
  cv.version_number,
  cv.original_filename,
  cv.storage_path,
  cv.mime_type,
  cv.file_size_bytes,
  cv.is_current,
  cv.extraction_status
FROM public.cv_versions AS cv
JOIN public.applications AS a
  ON a.id = cv.application_id
JOIN public.candidates AS c
  ON c.id = a.candidate_id
WHERE c.email IN (
  'phase-d.synthetic.candidate-one@example.test',
  'phase-d.synthetic.candidate-two@example.test'
)
ORDER BY a.application_ref, cv.version_number;

SELECT
  a.application_ref,
  ass.assessment_number,
  ass.status,
  ass.requires_human_review,
  ass.started_at,
  ass.completed_at,
  ass.ai_recommendation,
  ass.calculated_overall_score
FROM public.assessments AS ass
JOIN public.applications AS a
  ON a.id = ass.application_id
WHERE ass.provider = 'synthetic-phase-d-provider-v1'
  AND ass.model_name = 'synthetic-phase-d-model-v1'
  AND ass.prompt_version = 'synthetic-phase-d-prompt-v1'
  AND ass.output_schema_version = 'synthetic-phase-d-schema-v1'
ORDER BY a.application_ref;

SELECT
  a.application_ref,
  h.previous_status,
  h.new_status,
  h.change_reason
FROM public.application_status_history AS h
JOIN public.applications AS a
  ON a.id = h.application_id
JOIN public.candidates AS c
  ON c.id = a.candidate_id
WHERE c.email IN (
  'phase-d.synthetic.candidate-one@example.test',
  'phase-d.synthetic.candidate-two@example.test'
)
ORDER BY a.application_ref, h.created_at, h.id;

WITH ranked_recruiters AS (
  SELECT
    id,
    'Run-local Recruiter ' ||
      row_number() OVER (ORDER BY id)::text AS recruiter_label
  FROM public.profiles
  WHERE role = 'recruiter'
    AND is_active IS TRUE
)
SELECT
  a.application_ref,
  CASE
    WHEN h.previous_recruiter_id IS NULL THEN 'UNASSIGNED'
    ELSE previous_recruiter.recruiter_label
  END AS previous_assignment,
  CASE
    WHEN h.new_recruiter_id IS NULL THEN 'UNASSIGNED'
    ELSE new_recruiter.recruiter_label
  END AS new_assignment,
  h.reason
FROM public.assignment_history AS h
JOIN public.applications AS a
  ON a.id = h.application_id
JOIN public.candidates AS c
  ON c.id = a.candidate_id
LEFT JOIN ranked_recruiters AS previous_recruiter
  ON previous_recruiter.id = h.previous_recruiter_id
LEFT JOIN ranked_recruiters AS new_recruiter
  ON new_recruiter.id = h.new_recruiter_id
WHERE c.email IN (
  'phase-d.synthetic.candidate-one@example.test',
  'phase-d.synthetic.candidate-two@example.test'
)
ORDER BY a.application_ref, h.created_at, h.id;
