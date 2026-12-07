# GO integration plan — Markets and agro-climate UI (2026-12-08)

## Purpose

Integrate only the validated GO scope into the existing FreeData.AI interfaces. Reuse existing read paths and screens. Do not create a parallel dashboard or add a new data collection/ingestion system.

## Non-negotiable boundaries

- FreeData.AI consumes existing FreeData.td/Supabase data only.
- No changes to FreeData.td, source records, Supabase tables/views/materialized views, triggers, schedulers, or ingestion jobs.
- No production model, forecast algorithm, API contract, or database schema changes as part of the UI work unless a separate change is explicitly reviewed and approved.
- Keep FEWS NET and WFP analytically distinct where source identity matters.
- No causal claims, market-transmission predictions, arbitrage recommendations, yield predictions, or six-month forecast promotion.
- Do not represent regional satellite/modelled climate values as parcel measurements.

## Existing interface and service inventory

### Markets

- `frontend_flutter/lib/screens/markets_hub_screen.dart`: existing hub with tabs for Prices & forecasts, Intelligence, Surveillance, and Plan & credit.
- `frontend_flutter/lib/screens/market_intel_screen.dart`: existing product brief and PRO sections; already describes observed retail prices as information, not a forecast or investment advice.
- `frontend_flutter/lib/screens/analytics_screen.dart`: existing descriptive summary, price trends, regional comparisons, volatility, optional benchmark and scoped T+1 forecast.
- `src/analytics/service.py`: existing descriptive statistics, trends, regional comparison and forecast benchmark service.
- `src/market_intel.py`: existing product brief, market spread, entry brief and historical series calculations.
- `src/market_data.py`: existing read-only price-history loader and cache.

### Agriculture

- `frontend_flutter/lib/screens/agriculture_screen.dart`: existing regional agro-climate pre-diagnostic.
- `GET /api/v1/agro/zones` and `GET /api/v1/agro/zone-profile`: existing read endpoints.
- `src/agro_indicators.py`: existing validation and read model for `table_agro_indicators`.
- The UI already separates NASA POWER and Copernicus series and displays source provenance, spatial resolution, confidence and limitations.

## Critical blocker before market UI changes

The existing market panel is not source-faithful:

1. `sql/18_market_intel_panel.sql` groups by source, then selects the source with the largest record count for each product/market/month. If counts tie, it averages source means.
2. The resulting materialized view `mv_market_panel` drops the `source` column.
3. `src/market_data.py::_panel_to_frame` labels all returned rows as `source = "panel"`.
4. `src/market_intel.py::_product_frame` follows the same max-record-count selection rule when a source column is present.

This conflicts with the research requirement to keep FEWS NET and WFP distinct. Therefore, current combined-panel outputs must not be used to claim source-specific trends or comparisons. Do not change or refresh the materialized view as part of this plan.

**Required resolution, read-only and application-side:** inspect the existing `public.v_clean_markets` contract and current read permissions; if its `source` field is available, build the next UI data path from that existing view with explicit source selection/segmentation and bounded pagination. If this cannot be done safely within current API limits, keep source-combined summaries clearly labelled as combined/unknown and do not expose source-specific comparisons. No new database object is permitted.



### Access-control constraint discovered during Phase 0

- `public.v_clean_markets` has `security_invoker=on` and its underlying `public.table_public` has RLS enabled with no SELECT policy for `anon` or `authenticated`.
- The view grants SELECT to the API roles, but the invoker's RLS still applies. A public/anon request must not be assumed to return source rows.
- The existing backend configuration chooses `SUPABASE_KEY` before `SUPABASE_SERVICE_ROLE_KEY` for `settings.read_key`. The service-role variable exists in the Render configuration, but its live configured value/availability has not been verified here.
- Therefore Phase 0 must verify the effective backend credential and a read-only server-side query before implementing source-separated UI. Never expose the service-role key in Flutter, loosen RLS, add public policies, or alter the source view.
- Current source-specific coverage in `v_clean_markets` for the three cereals used in the research screen: FEWS NET 2,496 rows / 25 markets / 4 commodity labels; WFP 5,229 rows / 71 markets / 3 commodity labels; both span 2024-01 to 2026-10 in XAF/kg. These counts are view-level totals, not a claim that every commodity exists in both sources.

### Second market correctness guard

`market_spread()` can use the latest available month per market from a two-month window while comparing it with the latest national median. Before displaying a ranked comparison, require the same reference month for every included market or show each market's own reference month prominently and exclude stale observations from the same-month ranking. Never imply a same-month comparison when dates differ.

## Integration phases

### Phase 0 — Data contract and provenance guard (P0)

- Verify the exact existing `v_clean_markets` columns, source labels, unit normalization and available read path.
- Confirm source separation for FEWS NET and WFP without modifying Supabase.
- Verify month alignment and the treatment of missing/stale market observations.
- Add backend/unit tests for source separation, same-month comparisons, empty data and duplicate market-month handling.
- No UI or production change until these checks pass.

**Exit criteria:** every displayed market value has a known source or is explicitly labelled combined/unknown; every market comparison has an explicit common reference month; no source is silently discarded.

### Phase 1 — Market descriptive intelligence (P1)

Use the existing Markets Hub and Intelligence/Analytics screens; do not add a new screen.

- Make the selected product, data source, reference month, unit and number of contributing markets visible together.
- Present the observed median and historical monthly changes as descriptive observations.
- Add/clarify source-specific views only when Phase 0 proves the source field is preserved.
- Show market-to-market price gaps only as observed gross differences, before transport, storage, losses, taxes and financing.
- Add freshness/coverage context and calm empty/error states.
- Keep any forecast visually distinct from observed history; preserve the existing T+1 model unchanged and keep interval wording honest.

**Do not:** turn correlation candidates into UI rankings, market leaders, transmission alerts, arbitrage signals or recommendations.

### Phase 2 — Agro-climate descriptive evidence (P2)

Reuse the existing Agriculture screen and existing agro endpoints.

- Improve the visual hierarchy of region, latest reference date, indicator, value, unit and source.
- Keep NASA POWER, NASA POWER Agro and Copernicus ERA5-Land series separate.
- Display precipitation `mm/day` as a mean daily rate, not as accumulated monthly rainfall.
- Show the spatial resolution and confidence next to the chart, not only deep in the page.
- Keep national World Bank indicators visually distinct from regional climate observations.
- Preserve the parcel-level limitation and do not convert regional climate indicators into yield predictions or agronomic prescriptions.

### Phase 3 — Quality and UX validation (P3)

- Test narrow mobile widths (375 and 430 px), tablet (768 px) and desktop (1024, 1440 px).
- Verify chart labels, date ranges, units, source identity, missing-data states, stale-data labels and screen-reader summaries.
- Verify that a failed optional block does not hide valid observations elsewhere.
- Confirm that UI changes do not alter entitlements, model outputs, API schemas or source data.
- Run Flutter format/analyze/tests, Python tests, API contract/security tests and web release build.

## Acceptance checklist

- [ ] FEWS NET and WFP are not silently merged in source-specific analysis.
- [ ] Each market comparison is same-month or explicitly labelled with per-market dates.
- [ ] Every price chart shows product, unit, source, reference period and coverage.
- [ ] Observed values and T+1 forecasts are visually and verbally distinct.
- [ ] No claim of calibrated 80% intervals is introduced.
- [ ] Climate source series remain separate.
- [ ] Rainfall `mm/day` is not labelled as monthly accumulation.
- [ ] Regional satellite/modelled values are not described as parcel measurements.
- [ ] No source data, schema, materialized view, scheduler, model or production API is modified.
- [ ] Mobile and desktop tests pass with no overflow or misleading empty states.

## Current decision

- GO: descriptive market analytics, provided Phase 0 provenance and month-alignment guards pass.
- GO: descriptive agro-climate presentation using the existing regional indicator store.
- GO: data provenance, coverage and freshness communication.
- Research only: market co-movement and cointegration candidates.
- NO-GO: market transmission, causal claims, arbitrage recommendations, climate-driven yield predictions and new six-month forecasts.

## Related research record

The corrected full-family FEWS NET cointegration screen is documentation-only and has no product integration approval. It found no pair surviving both multiplicity correction and residual-lag sensitivity. Keep it out of production UI.
