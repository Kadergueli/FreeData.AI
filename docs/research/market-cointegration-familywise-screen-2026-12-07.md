# FEWS NET market-price cointegration: full-family screen and multiplicity control

**Date:** 2026-12-07  
**Status:** Exploratory screen only — **NO-GO** for declaring cointegration or integrating a market-transmission feature.

## Executive result

The previous ten-pair shortlist was expanded to the full admissible pair family for the three selected FEWS NET commodities. The screen contains **677 market pairs**:

| Commodity | Eligible markets | Pairs tested |
|---|---:|---:|
| Maize (Corn) | 19 | 171 |
| Millet | 23 | 253 |
| Sorghum (red) | 23 | 253 |
| **Total** | | **677** |

No pair passes either 5% Benjamini–Hochberg FDR control or 5% Bonferroni family-wise error control. The smallest conservative asymptotic MacKinnon p-value is approximately **0.000638** (maize Bousso–Kelo); its Bonferroni-adjusted p-value is approximately **0.432**. This is a strong-looking unadjusted candidate, but not evidence that survives the full search.

This screen is not a final cointegration study. The discovery window is only 24 monthly observations, 2026 has not yet been used for pair selection or validation in this full-family analysis, and the integration order of every individual price series is not conclusively established.

## Data and exclusions

Read-only source: existing FreeData.td Supabase view `public.v_clean_markets`, filtered to FEWS NET, XAF/kg, positive prices, January 2024–October 2026. Monthly values are arithmetic means of positive observations within commodity, market and month. The test uses log prices.

No production rows, schemas, source data, models, APIs, or deployments were changed.

Exclusions were applied before constructing the test family:

1. **Bodo and Peni maize:** each has an 11-month exactly flat price run (January–November 2025) already present in the FEWS NET raw payloads. All pair tests involving either market were excluded rather than allowing those plateaus to drive residual relationships.
2. **N'Djamena, Mil:** previously identified region/provenance mismatch; excluded from this market-pair analysis.
3. **N'Djamena (Agrégé):** only nine months are available in the selected period, so it does not meet the complete 24-month discovery window.

The 677 pairs all have 24 aligned monthly observations in January 2024–December 2025. The 2026 January–October observations remain reserved for a later holdout assessment and were not used to choose pairs in this screen.

## Integration-order pre-screen

An individual-series ADF screen was run for the 66 complete market series remaining after excluding the known N'Djamena region anomaly and the incomplete aggregate series. Bodo and Peni are retained in this individual-series diagnostic but excluded from the pair family because of their plateau.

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

The residual test used a pre-specified one-lag augmentation, with no intercept in the residual ADF regression:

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

## Strongest unadjusted candidates

| Commodity | Pair | Conservative residual ADF t | Approx. MacKinnon p |
|---|---|---:|---:|
| Maize | Bousso–Kelo | -4.669 | 0.000638 |
| Red sorghum | Bagasola–Faya | -4.446 | 0.001503 |
| Millet | Massakory–Moussoro | -4.400 | 0.001778 |
| Millet | Bagasola–Mao | -4.398 | 0.001792 |
| Millet | Amtiman–Peni | -4.389 | 0.001851 |
| Millet | Abeche–Biltine | -4.389 | 0.001852 |
| Red sorghum | Bongor–Sarh | -4.388 | 0.001859 |

These are candidates for future validation only. A pair can look compelling in a 24-month sample by chance, particularly when hundreds of pairs are examined.

## Multiple-testing correction

The family contains 677 pair hypotheses. The Bonferroni threshold is:

\[
\alpha_{Bonferroni}=0.05/677=0.00007386
\]

Results:

- Bonferroni discoveries at family-wise 5%: **0**.
- Benjamini–Hochberg discoveries at FDR 5%: **0**.
- Smallest unadjusted pair p-value: **0.000638**.
- Smallest Bonferroni-adjusted p-value: approximately **0.432**.

Therefore none of the 677 pairs can be promoted as a statistically supported cointegrated pair from this screen. This conclusion is about the current sample and method, not proof that no economic relationship exists.

## Limitations and next validation

1. The 24-month discovery sample is extremely short for cointegration tests with lagged residual dynamics.
2. The fixed one-lag specification is transparent and pre-specified, but serial dependence, seasonality and structural breaks may remain.
3. MacKinnon p-values are asymptotic. The finite-sample critical values are useful diagnostics, but a bootstrap that reproduces the null dependence structure is needed before a strong claim.
4. Both regression directions were screened conservatively, but the market-pair universe itself may still contain related markets, shared reporting practices and common shocks.
5. The 2026 holdout was not used in this family-wide discovery screen. It must remain untouched until a small number of candidates are frozen in advance.
6. A valid cointegration claim also requires credible I(1) inputs. Twenty of the 66 individual first-difference ADF checks are inconclusive.
7. Statistical cointegration would still not establish causal price transmission, arbitrage, profitability, transport feasibility or actionable market advice.

Recommended next step: pre-register a small candidate set from the discovery results, clarify the Bodo/Peni raw plateaus, wait for a longer untouched period, and run a dependence-aware finite-sample bootstrap with the exact selection and multiplicity procedure repeated inside each simulation.

## Gate

- Full-family descriptive screen: **GO — research only**.
- Unadjusted candidate ranking: **research leads only**.
- Cointegration claim after multiplicity correction: **NO-GO**.
- Price-transmission / arbitrage / logistics product feature: **NO-GO**.
- Production model, database, API or UI change: **not authorized and not performed**.
