# FEWS NET market-price cointegration: full-family screen and multiplicity control

**Date:** 2026-12-07  
**Status:** Exploratory screen only — **NO-GO** for declaring cointegration or integrating a market-transmission feature.

## Executive result

The previous ten-pair shortlist was expanded to the full admissible pair family for the three selected FEWS NET commodities. After applying all provenance and completeness exclusions consistently, the screen contains **659 market pairs**:

| Commodity | Eligible markets | Pairs tested |
|---|---:|---:|
| Maize (Corn) | 18 | 153 |
| Millet | 23 | 253 |
| Sorghum (red) | 23 | 253 |
| **Total** | | **659** |

With the pre-specified one-lag residual ADF specification, no pair passes either 5% Benjamini–Hochberg FDR control or 5% Bonferroni family-wise error control. The smallest conservative asymptotic MacKinnon p-value is approximately **0.000638** (maize Bousso–Kelo); its Bonferroni-adjusted p-value is approximately **0.420**. This is a strong-looking unadjusted candidate, but not evidence that survives the full search.

A critical sensitivity finding: with zero lagged residual differences, 14 pairs pass Bonferroni and 116 pass BH; with one or two lagged residual differences, **zero** pass either correction. The apparent discoveries are therefore highly specification-sensitive. No pair is robust to this lag sensitivity.

This screen is not a final cointegration study. The discovery window is only 24 monthly observations, and the integration order of every individual price series is not conclusively established.

## Data and exclusions

Read-only source: existing FreeData.td Supabase view `public.v_clean_markets`, filtered to FEWS NET, XAF/kg, positive prices, January 2024–October 2026. Monthly values are arithmetic means of positive observations within commodity, market and month. The test uses log prices.

No production rows, schemas, source data, models, APIs, or deployments were changed.

Exclusions were applied before constructing the test family:

1. **Bodo and Peni maize:** each has an 11-month exactly flat price run (January–November 2025) already present in the FEWS NET raw payloads. All maize pair tests involving either market were excluded rather than allowing those plateaus to drive residual relationships. Bodo and Peni remain eligible in the millet and sorghum families, where this maize-specific plateau was not observed.
2. **N'Djamena, Mil:** previously identified region/provenance mismatch; excluded from all three commodity pair families.
3. **N'Djamena (Agrégé):** only nine months are available in the selected period, so it does not meet the complete 24-month discovery window; excluded from all three families.

The 659 pairs all have 24 aligned monthly observations in January 2024–December 2025. The 2026 January–October observations were not used to select pairs in this full-family discovery screen.

## Integration-order pre-screen

An individual-series ADF screen was run for the 66 complete market series remaining after excluding the known N'Djamena region anomaly and the incomplete aggregate series. Bodo and Peni are retained in this individual-series diagnostic but excluded from maize pair tests because of their raw-data plateaus.

The fixed-lag-one ADF results on 24 log-price observations show:

- 0/66 series reject a unit root in levels at 5%.
- 46/66 reject a unit root after first differencing at 5%.
- 20/66 do not reject a unit root in first differences and therefore remain inconclusive at this sample size.

By commodity, the likely-I(1) pattern (fail to reject in levels, reject after differencing) is 13/20 maize, 17/23 millet and 16/23 red sorghum. This is only a low-power pre-screen; it does not prove every series is I(1). The 20 inconclusive first-difference tests prevent a blanket integration-order claim.

Ordinary ADF MacKinnon asymptotic p-values were used for this diagnostic (one series, constant in the level test). These p-values are not the cointegration p-values used below.

## Pairwise Engle–Granger-style screen

For each pair, the discovery-window long-run regression was estimated with an intercept:

\[
\log(P_{A,t}) = \alpha + \beta\log(P_{B,t}) + e_t
\]

The primary residual test used a pre-specified one-lag augmentation, with no intercept in the residual ADF regression:

\[
\Delta e_t = \rho e_{t-1} + \gamma\Delta e_{t-1} + u_t
\]

To reduce direction dependence of finite-sample Engle–Granger regression, both OLS directions (A on B and B on A) were tested. The pair-level statistic is the less-negative of the two residual ADF statistics, and its p-value is the corresponding MacKinnon p-value. This is a conservative intersection-style screen: a pair must look supportive in both directions.

MacKinnon cointegration p-values use the two-series (`N=2`), constant-trend (`c`) residual-based distribution. Finite-sample critical values were calculated with the MacKinnon 2010 table using 23 effective observations (the convention used by the Engle–Granger implementation):

| Nominal level | Critical value |
|---|---:|
| 1% | -4.436 |
| 5% | -3.615 |
| 10% | -3.234 |

The p-values are asymptotic MacKinnon approximations, not finite-sample bootstrap p-values. The finite-sample critical values are reported separately; neither is a substitute for a dependence-aware bootstrap.

## Strongest unadjusted candidates (one-lag primary specification)

| Commodity | Pair | Conservative residual ADF t | Approx. MacKinnon p |
|---|---|---:|---:|
| Maize | Bousso–Kelo | -4.669 | 0.000638 |
| Red sorghum | Bagasola–Faya | -4.446 | 0.001503 |
| Millet | Massakory–Moussoro | -4.400 | 0.001778 |
| Millet | Bagasola–Mao | -4.398 | 0.001792 |
| Millet | Abeche–Biltine | -4.389 | 0.001852 |
| Red sorghum | Bongor–Sarh | -4.388 | 0.001859 |
| Millet | Amtiman–Biltine | -4.328 | 0.002315 |
| Millet | Abeche–Amtiman | -4.269 | 0.002864 |

These are candidates for future validation only. A pair can look compelling in a 24-month sample by chance, particularly when hundreds of pairs are examined.

## Lag sensitivity and multiplicity

The same 659-pair family was re-tested with zero, one and two lagged residual differences. The first-stage regression, both-direction conservative rule, MacKinnon cointegration distribution and correction family were held fixed.

| Lagged residual differences | Unadjusted p < 0.05 | Bonferroni discoveries at 5% | BH discoveries at FDR 5% | Smallest p |
|---:|---:|---:|---:|---:|
| 0 | 233 | 14 | 116 | 0.0000000835 |
| 1 (primary) | 101 | 0 | 0 | 0.000638 |
| 2 | 26 | 0 | 0 | 0.007127 |

The zero-lag specification does not control for short-run residual dynamics and produces many more apparent discoveries. Adding one lag removes every family-wise and FDR discovery; adding two lags does the same. This extreme sensitivity means the current short sample cannot distinguish a stable long-run relation from a specification artifact. The zero-lag results must not be used to select product candidates.

For the primary one-lag test, the Bonferroni threshold is:

\[
\alpha_{Bonferroni}=0.05/659=0.00007587
\]

Results:

- Bonferroni discoveries at family-wise 5%: **0**.
- Benjamini–Hochberg discoveries at FDR 5%: **0**.
- Smallest unadjusted pair p-value: **0.000638**.
- Smallest Bonferroni-adjusted p-value: approximately **0.420**.

Therefore none of the 659 pairs can be promoted as a statistically supported cointegrated pair from this screen. This conclusion is about the current sample and method, not proof that no economic relationship exists.

## Limitations and next validation

1. The 24-month discovery sample is extremely short for cointegration tests with lagged residual dynamics.
2. The primary one-lag specification is transparent and pre-specified, but lag sensitivity shows the result is not robust. Serial dependence, seasonality and structural breaks may remain.
3. MacKinnon p-values are asymptotic. The finite-sample critical values are useful diagnostics, but a bootstrap that reproduces the null dependence structure is needed before a strong claim.
4. Both regression directions were screened conservatively, but the market-pair universe itself may still contain related markets, shared reporting practices and common shocks.
5. The 2026 period was not used to choose pairs in this full-family discovery screen. A separate fixed-parameter descriptive holdout assessment must be treated as exploratory, not as a new confirmatory test after selection.
6. A valid cointegration claim also requires credible I(1) inputs. Twenty of the 66 individual first-difference ADF checks are inconclusive.
7. Statistical cointegration would still not establish causal price transmission, arbitrage, profitability, transport feasibility or actionable market advice.

Recommended next step: do not promote any pair. Clarify the Bodo/Peni raw plateaus, extend the time series with future source updates, and run a dependence-aware finite-sample bootstrap with the exact selection and multiplicity procedure repeated inside each simulation.

## Gate

- Full-family descriptive screen: **GO — research only**.
- Unadjusted candidate ranking: **research leads only**.
- Cointegration claim after multiplicity correction and lag sensitivity: **NO-GO**.
- Price-transmission / arbitrage / logistics product feature: **NO-GO**.
- Production model, database, API or UI change: **not authorized and not performed**.
