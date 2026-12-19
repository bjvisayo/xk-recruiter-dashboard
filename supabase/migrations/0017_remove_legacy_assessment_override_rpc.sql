-- XK Recruiter Dashboard
-- Migration 0017: remove the legacy non-idempotent assessment override RPC
--
-- Apply only after all application instances use the five-argument RPC from
-- migration 0016 and the compatibility period has been verified.

DROP FUNCTION public.create_assessment_override(uuid, text, text, uuid);
