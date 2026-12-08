# Market data read-access path audit — 2026-12-08

## Scope

Static, read-only audit of the FreeData.AI backend configuration and market-data SQL path. No Render environment values were retrieved, printed, or changed. No Supabase query, write, schema change, policy change, or deployment was performed for this code audit.

## Findings

### 1. Backend key resolution

In `src/config.py`:

- `supabase_key` resolves to `SUPABASE_ANON_KEY` first, then `SUPABASE_KEY`.
- `read_key` resolves to `supabase_key` first, then `SUPABASE_SERVICE_ROLE_KEY`.
- Therefore, when either public-key variable is populated, the generic read path does not use the service-role key.
- `render.yaml` declares `SUPABASE_KEY` and `SUPABASE_SERVICE_ROLE_KEY` as externally configured variables (`sync: false`). This declaration does not establish which values are present in the live Render service.

### 2. Two distinct market-data paths

- `src/data_loader.py::_fetch_supabase_rest_view` reads `v_clean_markets` using `settings.read_key`. The view preserves source labels, but its underlying table has RLS enabled; prior database inspection found no SELECT policy for `anon` or `authenticated`. A public key must not be assumed to read these rows.
- `src/market_data.py::_load_history_rest` reads `mv_market_panel` using the same `settings.read_key`.
- `sql/18_market_intel_panel.sql` explicitly grants SELECT on `public.mv_market_panel` to `anon` and `authenticated`. This materialized view is therefore the intended public aggregate path, subject to its actual existence and refresh state.

### 3. Provenance limitation in the aggregate panel

The materialized view groups observations by source, chooses the source with the largest observation count for each product/market/month, averages source means on ties, and then emits only commodity, province, market, months, and prices. The `source` field is dropped.

`src/market_data.py::_panel_to_frame` then labels every reconstructed row `source = "panel"`. This is not source attribution and cannot support FEWS NET/WFP-separated comparisons.

### 4. Current conclusion

- Public aggregate price history can use the existing materialized view without exposing privileged credentials.
- Source-separated market analysis cannot be recovered from that panel after aggregation.
- The existing raw-view path is not proven to work with the effective Render read credential.
- This repository audit cannot confirm live Render variable presence or the credential actually used at runtime. That requires a secret-safe runtime check which reports only booleans / access status and never the key, prefix, or value.

## Safe next step

1. Inspect Render environment-variable metadata without retrieving values.
2. Add or use a backend-only, secret-safe diagnostic that reports whether the required service-role variable is configured and whether a minimal read-only query against `v_clean_markets` succeeds.
3. Keep service-role credentials server-side only. Do not place them in Flutter, Firebase config, logs, responses, or client-visible diagnostics.
4. If the runtime check succeeds, implement source-separated market reads in the backend only, with explicit pagination, bounded columns/date range, and tests. If it fails, stop and report the missing configuration; do not loosen RLS or alter the source database.
5. Keep the public aggregate panel unchanged until a source-faithful replacement is validated.

## Non-goals and safeguards

- No new tables, views, RPCs, triggers, ingestion, collectors, or schedulers.
- No changes to FreeData.td or its source database schema/policies.
- No production source-data writes or model changes.
- No source-separated UI claim until the backend read path is verified.
