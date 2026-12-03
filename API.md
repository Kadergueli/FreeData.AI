# FreeData.AI — REST API Reference

Base URL (production): `https://freedata-ai.onrender.com`

## Public & Market Data
- `GET /api/v1/health` — Service status, backend mode, dataset freshness, and series counts.
- `GET /api/v1/metadata` — Tracked products, provinces, markets, sources, and periods.
- `GET /api/v1/forecasts?province=&commodity=&limit=100` — Forecast records and 80% intervals.

## Agriculture — Regional Agro-climate
- `GET /api/v1/agro/zones` — Lists covered regional hubs, provinces, available indicator keys, first/last reference dates, data availability, provenance, and known limitations.
  - Response fields: `title`, `data_available`, `zones[]`, `provenance` (regional and national), and `limitations[]`.
  - Coverage combines NASA POWER Agro, NASA POWER, Copernicus ERA5-Land, and national indicators where available.
- `GET /api/v1/agro/zone-profile?region={region}` — Returns the regional agro-climate pre-diagnostic for a supported hub.
  - Required query parameter: `region` (2–80 characters; must match a supported regional hub, not the national aggregate).
  - Response fields: `title`, `region`, `province`, `indicator_labels`, `series`, `latest`, `baseline`, `alerts`, `hydric_risk_signals`, `stale`, `provenance`, `national`, and `limitations`.
  - NASA POWER and Copernicus ERA5-Land precipitation/temperature series are kept separate; Copernicus keys use the `_copernicus` suffix.
  - Unknown or unsupported regions return `404`; a supported region with no regional observations returns `503`.
  - This is a regional satellite/modelled-data pre-diagnostic, not a parcel-level measurement or agronomic prescription.

## Chat Engine
- `POST /api/v1/chat`
  - Body: `{"message": "...", "history": [...], "tier": "free|premium", "study_context": {...}}`
  - Headers: `X-Premium-Key` (required when `tier == "premium"`)
  - Returns: `reply`, `intent`, `entities`, `sources`, `chart`, `summary`, `client_state` (includes `study_context`), `follow_ups`.

## Analytics Entitlements
- `GET /api/v1/anomalies`, `GET /api/v1/studies/seasonality`, and `GET /api/v1/analytics/anomalies` — Require `advanced_analytics` or a valid partner Premium key.
- `GET /api/v1/analytics/forecast-benchmark` — Standard analytics endpoint; available without the advanced analytics entitlement.

## PRO Market Studies & Async Jobs
- `POST /api/v1/reports/market-study` — Returns the structured study dossier; requires `pro_pdf_reports` (Trial and Premium) or a valid partner Premium key.
- `POST /api/v1/reports/market-study/pdf` — Returns the validated PDF; requires `pro_pdf_reports` (Trial and Premium) or a valid partner Premium key.
- `POST /api/v1/reports/jobs` — Requires `async_report_jobs` (Premium only) or a valid partner Premium key, in addition to an authenticated owner.
- `GET /api/v1/reports/jobs/{job_id}` — Poll job `status`, `progress_pct`, `validation`, `study_id`, `version_number` for its authenticated owner.
- `GET /api/v1/reports/jobs/{job_id}/pdf` — Download completed job PDF for its authenticated owner.

## Persistent Projects & Versions (Requires `X-User-Id` or valid `X-Premium-Key`)
- `POST /api/v1/projects` — Create project (`name`, `description`, `study_context`, `idempotency_key`).
- `GET /api/v1/projects?include_archived=false&limit=50&offset=0` — Paginated project list.
- `GET /api/v1/projects/{project_id}` — Project details, `study_context`, conversations, studies.
- `PATCH /api/v1/projects/{project_id}` — Rename, update description/context, archive/restore.
- `DELETE /api/v1/projects/{project_id}?confirm=true` — Safe delete.
- `POST /api/v1/projects/{project_id}/conversations` & `/messages` — Persist conversations and context updates.
- `POST /api/v1/projects/{project_id}/studies` — Generate & store a new study version (`v1`, `v2`, ...).
- `GET /api/v1/projects/{project_id}/studies/{study_id}/versions` — List versions.
- `GET /api/v1/projects/{project_id}/studies/{study_id}/compare?v1=1&v2=2` — Compare two versions.
- `GET /api/v1/projects/{project_id}/studies/{study_id}/versions/{version_number}/pdf` — Download version PDF.

## Admin & Observability (`X-Admin-Token`)
- `GET /api/v1/metrics` — Aggregate request counts, 4xx/5xx errors, QA blocks, and average latency.
- `POST /api/v1/refresh` — Reload Gold tables in memory.
