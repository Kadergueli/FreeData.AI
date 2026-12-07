# FEWS NET market price cointegration screen — 2026-12-07

## Decision

**Research only — NO-GO for product integration, market-arbitrage claims, or predictive use.**

This is a small-sample, pre-screened Engle–Granger-style diagnostic on ten previously selected FEWS NET market pairs. It does not establish market integration or causal price transmission. The 2026 holdout contains only ten monthly observations, and formal finite-sample critical values / multiplicity-adjusted inference have not been computed.

A material source-data issue was also found: the maize prices for Bodo and Peni are exactly flat for January–November 2025 in the FEWS NET raw payloads. That pair is excluded from the cointegration screen pending source clarification.

## Scope and source

- Database: existing FreeData.td Supabase project, queried read-only.
- View: `public.v_clean_markets`; raw provenance: `public.table_raw`.
- Source filter: FEWS NET; unit: XAF/kg.
- Commodities: maize (corn), millet, red sorghum.
- Period: January 2024–October 2026.
- Monthly series: 34 observations per market for the ten screened pairs.
- Discovery window: January 2024–December 2025 (24 observations).
- Temporal holdout: January–October 2026 (10 observations).
- No source rows, schema, model, API, or production configuration were changed.

Monthly market prices were formed as the mean of positive values within market, product and month. The two market series were aligned by calendar month. The analysis uses log prices.

## Critical data-quality finding: Bodo–Peni maize plateau

The cleaned monthly series show 11 consecutive identical values for each market:

| Market | Period | Repeated value |
|---|---|---:|
| Bodo | Jan–Nov 2025 | 275.154 XAF/kg |
| Peni | Jan–Nov 2025 | 285.516 XAF/kg |

This was traced to the raw FEWS NET payloads in `public.table_raw`:

- Batch 1295: indicator `Maize (Corn) price (retail) - Bodo`, region Logone Oriental; all 11 monthly values are 275.154.
- Batch 1297: indicator `Maize (Corn) price (retail) - Peni`, region Mandoul; all 11 monthly values are 285.51599999999996.

The repeated observations are already present in the raw payload; this is not introduced by the monthly aggregation. The cause at the FEWS NET collection/reporting level is not established. The pair is excluded from this screen and should not be used to support a market relationship until clarified.

## Method

For each pair, discovery-window OLS was estimated:

\[
\log(P_{A,t}) = \alpha + \beta\log(P_{B,t}) + e_t
\]

Residuals \(e_t\) were then screened with two residual autoregression specifications:

- ADF(0): \(\Delta e_t = \rho e_{t-1} + u_t\)
- ADF(1): \(\Delta e_t = \rho e_{t-1} + \gamma\Delta e_{t-1} + u_t\)

The reported statistic is the ordinary t-statistic on \(\rho\). These are sensitivity diagnostics, **not formal p-values**. No claim of statistical significance is made: residual-based Engle–Granger critical values differ from ordinary ADF critical values, and finite-sample calibration is especially important with only 24 discovery observations. The one-lag specification is included to expose sensitivity to short-run residual dynamics, not to guarantee adequate serial-correlation correction.

The discovery-window intercept and slope were held fixed in 2026. Holdout residuals are therefore genuinely out-of-sample relative to the fitted long-run relation; they were not refitted in 2026.

## Pair-level results

All values below use 24 discovery months and 10 holdout months.

| Product | Market pair | Discovery beta | Residual ADF(0) t | Residual ADF(1) t | Holdout residual: first → last |
|---|---|---:|---:|---:|---:|
| Maize | N'Djamena Atrone–Dembe | 0.974 | -3.039 | -2.514 | -0.024 → -0.008 |
| Millet | Abeche–Adre | 1.241 | -3.813 | -3.237 | +0.008 → -0.022 |
| Millet | Bagasola–Bol | 1.026 | -5.160 | -3.488 | +0.008 → +0.003 |
| Millet | Bagasola–Mao | 1.129 | -4.598 | -4.398 | +0.038 → +0.001 |
| Millet | Bol–Mao | 1.095 | -4.588 | -3.479 | +0.027 → -0.003 |
| Millet | N'Djamena Atrone–Dembe | 1.055 | -3.248 | -2.474 | -0.014 → -0.010 |
| Red sorghum | Bodo–Moundou | 1.347 | -2.728 | -3.791 | -0.178 → +0.059 |
| Red sorghum | Kelo–Moundou | 1.056 | -3.885 | -3.978 | +0.066 → +0.217 |
| Red sorghum | Mao–Moussoro | 0.987 | -5.035 | -3.581 | -0.006 → 0.000 |
| Red sorghum | N'Djamena Atrone–Dembe | 0.902 | -5.413 | -3.098 | -0.001 → +0.052 |

The holdout residuals are log-price residuals, not XAF/kg price gaps. Their movement is descriptive only. For example, Kelo–Moundou's residual widens materially, while Mao–Moussoro remains close to zero in this short holdout. This does not prove a stable equilibrium or arbitrage opportunity.

## Interpretation

1. **No pair receives a GO for market integration.** The strongest-looking residual statistics are sensitive to lag specification, and no correctly calibrated Engle–Granger p-values or family-wise multiple-testing correction have been established.
2. **Millet Bagasola–Mao is the most consistent diagnostic candidate** across the two residual lag specifications (t = -4.598 and -4.398), with the fixed discovery relation's holdout residual moving from +0.038 to +0.001. It remains a candidate for further research only.
3. **Millet Bagasola–Bol and Bol–Mao** show more negative ADF(0) than ADF(1) statistics, so their apparent evidence weakens when one lagged residual difference is included.
4. **Sorghum Kelo–Moundou** has negative residual statistics in both specifications, but the fixed-relation holdout residual widens from +0.066 to +0.217. That is not reassuring out-of-sample behavior.
5. **Maize Bodo–Peni is invalidated as a candidate** by the raw-data plateau and is excluded from all subsequent inference.
6. The sample is too short to support seasonal adjustment, structural-break analysis, reliable bootstrap critical values, and independent post-selection validation all at once.

## Required next research before any GO

1. Clarify the 11-month Bodo and Peni plateaus with FEWS NET source metadata or later raw extracts. Do not smooth, interpolate, or overwrite these values.
2. Expand the time series with future source updates; preserve the fixed holdout protocol and do not recycle 2026 for candidate selection.
3. Use a residual-based Engle–Granger implementation with MacKinnon finite-sample critical values or a pre-specified bootstrap that respects serial dependence.
4. Test lag sensitivity, deterministic terms, structural breaks and seasonal effects; report the exact specification selected before testing.
5. Correct for the full family of market-pair tests, not only the ten shortlisted pairs.
6. Require a later untouched holdout and stability of the fitted relationship before describing any pair as cointegrated.
7. Only after those checks consider economic interpretation; transaction costs, transport, market access, quality differences and timing must be evaluated separately before any arbitrage or logistics claim.

## Final gate

- Data read-only audit: **GO**.
- Exploratory residual diagnostics: **GO, research only**.
- Claim of cointegration / price transmission: **NO-GO**.
- Market-arbitrage, logistics or forecasting feature: **NO-GO**.
- Production model or database modification: **not performed**.
