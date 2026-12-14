# Market forecast horizon research — 6 December 2026

## Scope and safety

This is a read-only research benchmark. It does not alter `public.table_public`, `public.v_clean_markets`, production forecast tables, the model registry, Render, Firebase, or any deployed model.

The source payloads were collected on 5 December 2026, but their latest actual observation is October 2026. Collection time is not treated as an observation date.

## P0 — source ingestion and identity

- The computed view `public.v_clean_markets` caused PostgreSQL statement timeouts (SQLSTATE 57014) when paginated repeatedly.
- The research reader now filters the indexed base table `public.table_public` by sector, source and `date_reference`, using monthly partitions and bounded keyset pages.
- SQL equivalence check against the clean view: 51,113 rows compared, zero mismatches for source, month, price, unit, province, market, canonical product, source product label and outlier flag.
- Product identity keeps both canonical `commodity_std` and normalized `commodity_source_label` variant. Case and whitespace are normalized; semantic variants are not fuzzily merged.
- Series identity retains source, province, market, product, variant and native unit.

## P1 — grouped rolling-origin benchmark

- 50,626 positive, non-outlier rows after identity and null checks.
- 97,672 eligible supervised samples.
- Eight rolling origins are available for the 1-month benchmark: February–September 2026.
- Latest actual observation: October 2026.
- Scored units: `xaf/kg` and `xaf/l`.
- `xaf/ea`: 72 series, maximum history 9 months; `xaf/head`: 57 series, maximum history 8 months. Neither reaches the 18-observation minimum, so neither is scored.
- Forecasts are evaluated only where the target month is actually observed. Missing months are not imputed as target values.
- Lag names are calendar-correct: `price_at_origin` is current price; `lag_1` is the previous calendar month. Rolling means include calendar-window coverage features.

### Mean sMAPE by horizon

| Unit | Horizon | MA3 | Naive last | HistGradientBoosting | Ridge |
|---|---:|---:|---:|---:|---:|---:|
| XAF/kg | 1 | 13.10% | 14.76% | 16.09% | 17.68% |
| XAF/kg | 2 | 13.74% | 15.99% | 16.40% | 19.87% |
| XAF/kg | 3 | 14.14% | 15.86% | 17.50% | 22.04% |
| XAF/kg | 4 | 14.45% | 16.86% | 18.87% | 24.75% |
| XAF/kg | 5 | 16.04% | 17.28% | 21.56% | 33.93% |
| XAF/kg | 6 | 17.12% | 18.06% | 27.12% | 48.12% |
| XAF/kg | 7 | 16.14% | 16.70% | 30.17% | 76.61% |
| XAF/kg | 8 | 17.53% | 18.59% | 39.43% | 112.29% |
| XAF/l | 1 | 7.48% | 8.15% | 8.86% | 9.56% |
| XAF/l | 2 | 4.93% | 8.21% | 7.22% | 7.81% |
| XAF/l | 3 | 7.71% | 8.28% | 8.99% | 9.79% |
| XAF/l | 4 | 7.96% | 8.11% | 8.05% | 9.27% |
| XAF/l | 5 | 8.76% | 9.11% | 10.29% | 10.66% |
| XAF/l | 6 | 8.40% | 9.12% | 10.73% | 9.24% |

### Seasonal comparator correction — 7 December 2026

A review found that the first benchmark version silently substituted the latest price when the same series had no observation 12 calendar months before the target. That is not a seasonal-naive forecast. This fallback has been removed.

Seasonal-naive results below are calculated only on rows where a real prior-year observation exists. MA3, naive-last and ML are re-scored on those exact same rows, so the comparison is paired and uses identical observations. The seasonal column from the first version of the table above is superseded; the other all-eligible MA3/naive/ML metrics remain unchanged.

| Unit | Horizon | Matched rows | MA3 sMAPE | Seasonal-naive sMAPE |
|---|---:|---:|---:|---:|
| XAF/kg | 1 | 9,216 | 12.24% | 24.95% |
| XAF/kg | 2 | 7,871 | 13.20% | 24.24% |
| XAF/kg | 3 | 6,462 | 13.37% | 22.66% |
| XAF/kg | 4 | 5,043 | 14.64% | 22.63% |
| XAF/kg | 5 | 3,985 | 16.42% | 20.76% |
| XAF/kg | 6 | 2,852 | 17.43% | 19.52% |
| XAF/kg | 7 | 1,696 | 16.14% | 18.49% |
| XAF/kg | 8 | 743 | 17.55% | 18.24% |
| XAF/l | 1 | 360 | 7.48% | 18.85% |
| XAF/l | 2 | 300 | 4.93% | 16.40% |
| XAF/l | 3 | 240 | 7.71% | 14.84% |
| XAF/l | 4 | 180 | 7.96% | 7.39% |
| XAF/l | 5 | 120 | 8.76% | 7.43% |
| XAF/l | 6 | 60 | 8.40% | 9.23% |

### Model decision

- For XAF/kg, MA3 is best among the tested methods at all eight pooled horizons.
- For XAF/l, MA3 is best at four of six horizons; seasonal naive is better at horizons 4 and 5.
- Neither Ridge nor HistGradientBoosting beats MA3 at any pooled horizon in either unit.
- The automatic promotion gate rejects ML promotion: 0/8 wins for XAF/kg and 0/6 for XAF/l. The best ML candidate's mean sMAPE is 50.17% worse than MA3 for XAF/kg and 18.36% worse for XAF/l.
- Horizon 6 is not yet a robust deployment claim: XAF/kg has only three usable rolling origins; XAF/l has only one. Horizon 8 has only one XAF/kg origin and no XAF/l result.

## P2 — uncertainty and publication gate

The nominal 80% empirical intervals use residuals from strictly earlier rolling origins. They are not formal conformal guarantees under non-stationary time series.

For MA3, observed coverage by horizon was:

| Unit | H1 | H2 | H3 | H4 | H5 | H6 | H7 | H8 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| XAF/kg | 79.0% | 75.1% | 83.0% | 68.1% | 73.3% | 75.8% | 70.9% | Not available |
| XAF/l | 93.0% | 56.7% | 80.6% | 63.3% | 86.7% | Not available | Not available | Not available |

The intervals fail the publication gate: several horizons under-cover materially, and some longer horizons have too few prior residuals for calibration. Do not label these ranges as calibrated 80% intervals or display them as reliable production bounds.

Coverage is also unstable across forecast origins, not merely low in aggregate. Examples for the MA3 interval:
- XAF/kg, horizon 1: 83.9% at origin March 2026, then 47.9% at April 2026.
- XAF/kg, horizon 2: 33.2% at March 2026.
- XAF/kg, horizon 4: 62.4% at March and 60.1% at April 2026.
- XAF/l, horizon 2: 15.0% at June and 25.0% at July 2026.
- XAF/l, horizon 4: 56.7% at April and 70.0% at May 2026.

The benchmark reports interval coverage by unit, family, horizon and origin. The fail-closed publication gate checks aggregate unit and family coverage, under-coverage at adequately sized origins, missing unit/family groups, and requires at least three adequately sized calibrated origins for each eligible family/horizon group. The three-origin minimum is an operational evidence floor, not a statistical guarantee.

## Market and product diagnostics

- Product errors are heterogeneous. Wheat flour and rice variants are relatively stable in the pooled product metrics; dried fish, sweet potatoes, salt and some legumes show high errors.
- For horizon 6 in XAF/kg, only 16 market-family groups pass the 20-prediction threshold; all are cereals/flours. Market-product groups are sparse (32 groups, three origins, usually 5–6 predictions). This is insufficient to generalize market-specific reliability to all products.
- Use product, variant, market, origin and unit diagnostics together. A strong pooled mean must not hide a weak product or a market with sparse evidence.

## P3 — forecast UI contract

The existing Forecast screen already shows the latest observed price and month, source, one-month forecast month, interval status/evidence and a product-level track-record banner.

This research adds the validation sample size and number of rolling origins to that reliability banner. It does not add a six-month production forecast or change the deployed model.

Until the publication gate passes:
- Keep the existing production horizon unchanged.
- Do not show the research interval as a calibrated production interval.
- Do not label a six-month estimate as reliable: the six-month backtest has only 3 origins for XAF/kg and 1 for XAF/l.
- Preserve explicit source, last-observation date, product variant, native unit, sample size and interval status.
- If evidence is insufficient or interval coverage fails, display an indicative/caution state rather than a confident badge.

## Decision

**Keep the current production model and data untouched. Do not promote Ridge or HistGradientBoosting. Do not expose a six-month production forecast or calibrated research interval yet.** Continue collecting updated source observations and rerun the same grouped rolling-origin protocol when the source data advance enough to provide additional six-month origins.
