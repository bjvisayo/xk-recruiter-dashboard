# XK Recruiter Dashboard Environment Configuration

**Status:** Task 1.3 implementation documentation  
**Scope:** Environment separation and configuration only

This document describes how to configure the reusable XK Recruiter Dashboard codebase across Development, Demo, and Production. It does not create Supabase, authentication, n8n, Gemini, Gmail, or Google Sheets integrations.

## Configuration principles

- Supabase is the future system of record; each environment uses an independent Supabase project, database, and Storage.
- Each agency production deployment is independent. The master codebase is reused, but agency data and credentials are not shared.
- Demo data must be synthetic or appropriately anonymized. Never copy real candidate CVs or personal information into Demo.
- Environment variables hold deployment-level configuration. Editable agency settings belong in the future database-backed settings model, not in browser-visible configuration.
- Validate required variables at the point where the corresponding integration is implemented. The current application must start without future integration credentials.
- No secret is prefixed with `NEXT_PUBLIC_`.

## Environment variable inventory

| Variable | Classification | Environments | Status | Purpose |
|---|---|---|---|---|
| `APP_ENV` | General/server-side | Development, Demo, Production | Required for deployment separation; not currently consumed by the UI | Explicit environment identifier: `development`, `demo`, or `production`. |
| `NEXT_PUBLIC_APP_URL` | Public | Development, Demo, Production | Reserved for public links and communication workflows | Browser-safe base URL for this deployment. |
| `NEXT_PUBLIC_SUPABASE_URL` | Public | Development, Demo, Production | Reserved for the Supabase client task | URL of the isolated Supabase project. |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Public | Development, Demo, Production | Reserved for the Supabase client task | Public anonymous key used by the browser-safe Supabase client. |
| `SUPABASE_SERVICE_ROLE_KEY` | Server-only | As required, never browser-exposed | Reserved | Privileged server-side Supabase operations only, if approved and necessary. |
| `N8N_BASE_URL` | Server-only | Development, Demo, Production when n8n calls are implemented | Reserved | Environment-specific n8n endpoint. |
| `N8N_WEBHOOK_SECRET` | Server-only | Development, Demo, Production when webhook calls are implemented | Reserved | Authentication for approved server-to-n8n webhook calls. |

Gemini, Gmail, Google Sheets, and n8n workflow credentials are intentionally not duplicated in Next.js environment variables. The approved architecture places those credentials in the n8n credential manager or equivalent secret store when those integrations are implemented.

The public Supabase key is not a secret, but it still must point only to the intended isolated environment. The service-role key and webhook secret are secrets and must never appear in client components, `NEXT_PUBLIC_*` variables, logs, error messages, or Git.

## `.env.example` and local setup

The root [.env.example](../.env.example) contains placeholders only. It is safe to commit and is explicitly unignored by `.gitignore`.

For local Development:

1. Copy `.env.example` to `.env.local`.
2. Set `APP_ENV=development`.
3. Use only Development Supabase/n8n values when those integrations are later configured.
4. Keep `.env.local` outside Git; do not paste its contents into issues, logs, screenshots, or error reports.

The current application does not require Supabase or n8n credentials to start because those integrations are not implemented yet. Future server-only modules must validate their own required variables when invoked and must report variable names or configuration categories—not secret values—when configuration is missing.

## Environment separation

### Development

- Local Next.js development.
- Dedicated Development Supabase project and Storage.
- Separate Development n8n configuration and credentials.
- Synthetic or appropriately anonymized data only.

### Demo

- Separate Demo deployment/configuration and independent Supabase project/Storage.
- Independent Demo n8n configuration and credentials.
- Realistic synthetic recruitment data only.
- No fallback to Development credentials.

### Production

- One agency per deployment.
- Agency-specific Vercel project/deployment, Supabase project/Storage, n8n configuration, domain, and credentials.
- Real candidate data only in the agency’s restricted Production environment.
- Production backup, recovery, monitoring, and rollback procedures.
- No fallback to Development or Demo credentials.

Do not use a `demo=true` flag or a shared database as a substitute for environment isolation.

## Vercel configuration

These settings are the required configuration for future Vercel setup. The live Vercel dashboard has not been inspected, so these settings are not claimed as verified.

| Setting | Required value |
|---|---|
| Framework preset | Next.js |
| Root directory | Repository root (`/`) |
| Install command | `npm ci` using the committed `package-lock.json` |
| Build command | `npm run build` |
| Output directory | Next.js default; do not override unless a later deployment requirement establishes one |
| Environment variables | Assign values separately to Development, Preview, and Production scopes |

Recommended deployment separation:

- Use local Development for feature work.
- Use a separate Demo Vercel project/configuration for sales demonstrations.
- Use a separate Production Vercel project/configuration for each agency deployment.
- Keep Preview deployments tied to the appropriate non-production project and data.
- Review the diff and run type-check, lint, tests, and build before deployment.
- Promote only from an approved commit; retain the previous deployment for rollback.
- Never edit Production environment values or n8n workflow logic without an auditable recovery path.

## Secret-handling checklist

- `.env.local`, `.env.development.local`, `.env.test.local`, and `.env.production.local` remain ignored by Git.
- `.env.example` contains placeholders only.
- No privileged key uses the `NEXT_PUBLIC_` prefix.
- Server-only values are not imported by client components or exported from browser-accessible modules.
- Supabase service-role access, if later required, stays in trusted server-side operations.
- Gemini, Gmail, Google Sheets, and n8n provider credentials remain in n8n’s credential manager when n8n owns the integration.
- Do not log secrets, tokens, full signed URLs, CV contents, or unnecessary candidate data.
- Rotate credentials after personnel changes or incidents.

## Future configuration work

The following remain outside Task 1.3 and require their approved implementation tasks:

- Supabase client, project, migrations, Auth, Storage, and RLS.
- n8n queue, webhook/RPC access, workflow credentials, and integration contract implementation.
- Gemini, Gmail, and Google Sheets provider settings.
- Agency branding, thresholds, templates, retention, and feature settings in the database-backed agency configuration.
- Vercel project creation, domains, environment values, backups, monitoring, and rollback verification.
