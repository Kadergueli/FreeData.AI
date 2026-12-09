"""Read-only rolling-origin comparison of deployed T+1 and log-ratio models.

Uses the same Supabase source snapshot and origin protocol as
scripts.benchmark_forecast_horizons. No database or production writes.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
import pandas as pd

from scripts import benchmark_forecast_horizons as base
from src.forecasting import run_forecasting_pipeline


def _score(actual, predicted):
    a = np.asarray(actual, dtype=float)
    p = np.asarray(predicted, dtype=float)
    keep = np.isfinite(a) & np.isfinite(p) & (a > 0) & (p > 0)
    a, p = a[keep], p[keep]
    if not len(a):
        return {"n": 0, "smape_pct": None, "mae": None}
    err = np.abs(a - p)
    return {
        "n": int(len(a)),
        "smape_pct": round(float(np.mean(200 * err / (np.abs(a) + np.abs(p)))), 3),
        "mae": round(float(np.mean(err)), 3),
    }


def _origins(samples, latest, max_horizon, requested):
    candidate = sorted(samples["origin_month"].unique())
    eligible = [
        x for x in candidate
        if pd.Period(x, freq="M") >= latest - max_horizon
        and pd.Period(x, freq="M") < latest
    ]
    return eligible[-requested:]


def _logratio_experiment(df, origins, args):
    from sklearn.ensemble import HistGradientBoostingRegressor
    from sklearn.linear_model import Ridge

    results = []
    for origin in origins:
        origin_period = pd.Period(origin, freq="M")
        train_all = df[
            (df["origin_month"] < origin)
            & (df["target_month"].map(lambda x: pd.Period(x, freq="M")) <= origin_period)
        ].copy()
        test_all = df[df["origin_month"] == origin].copy()
        for unit in sorted(test_all["unit_clean"].dropna().unique()):
            train = train_all[train_all["unit_clean"] == unit]
            test = test_all[test_all["unit_clean"] == unit]
            if len(train) < args.min_train_rows or test.empty:
                continue
            x_train = train[base.NUMERIC + base.CATEGORICAL]
            x_test = test[base.NUMERIC + base.CATEGORICAL]
            y_train = np.log(
                train["actual"].to_numpy(float)
                / train["price_at_origin"].to_numpy(float)
            )
            for name, model in (
                ("ridge_log_ratio", base._pipeline(Ridge(alpha=25.0), scale=True)),
                ("hist_gradient_boosting_log_ratio", base._pipeline(
                    HistGradientBoostingRegressor(
                        max_iter=120, max_leaf_nodes=15, learning_rate=0.06,
                        l2_regularization=2.0, random_state=42,
                    ), scale=False,
                )),
            ):
                model.fit(x_train, y_train)
                ratio = np.exp(np.clip(model.predict(x_test), -2.0, 2.0))
                part = test[[
                    "unit_clean", "origin_month", "horizon", "actual",
                    "price_at_origin", "baseline_last", "baseline_ma3",
                    "baseline_seasonal",
                ]].copy()
                part["model"] = name
                part["predicted"] = test["price_at_origin"].to_numpy(float) * ratio
                results.append(part)
            for col, name in (
                ("baseline_last", "naive_last"),
                ("baseline_ma3", "moving_average_3"),
                ("baseline_seasonal", "seasonal_naive_12"),
            ):
                part = test[[
                    "unit_clean", "origin_month", "horizon", "actual",
                    "price_at_origin",
                ]].copy()
                part["model"] = name
                part["predicted"] = test[col].to_numpy(float)
                results.append(part)
    if not results:
        return pd.DataFrame()
    return pd.concat(results, ignore_index=True)


def _two_way_block_bootstrap(
    paired,
    *,
    bootstrap_replicates=2000,
    seed=20261209,
    block_lengths=(2, 3),
):
    """Exploratory two-way resampling of whole markets and contiguous origins.

    All products from the same source/province/market are kept in one market
    cluster so shared local shocks are not broken into independent series.
    """
    market_keys = ["source", "province", "market_name"]
    cluster_codes = paired.groupby(
        market_keys, dropna=False, sort=False
    ).ngroup().to_numpy(dtype=int)
    n_clusters = int(cluster_codes.max()) + 1 if len(cluster_codes) else 0
    origins = sorted(paired["origin_month"].astype(str).unique())
    origin_codes = pd.Categorical(
        paired["origin_month"].astype(str), categories=origins, ordered=True
    ).codes
    n_origins = len(origins)
    delta_mae_rows = paired[
        "delta_abs_error_with_minus_without"
    ].to_numpy(dtype=float)
    delta_smape_rows = paired[
        "delta_smape_with_minus_without"
    ].to_numpy(dtype=float)

    output = []
    if n_clusters == 0 or n_origins == 0 or bootstrap_replicates <= 0:
        return output

    for requested_block_length in block_lengths:
        block_length = min(int(requested_block_length), n_origins)
        if block_length < 1:
            continue
        rng = np.random.default_rng(seed + block_length)
        mae_draws = np.empty(bootstrap_replicates, dtype=float)
        smape_draws = np.empty(bootstrap_replicates, dtype=float)
        blocks_per_draw = int(np.ceil(n_origins / block_length))

        for draw_index in range(bootstrap_replicates):
            sampled_clusters = rng.integers(
                0, n_clusters, size=n_clusters
            )
            cluster_counts = np.bincount(
                sampled_clusters, minlength=n_clusters
            )

            # Use non-circular moving blocks: wrapping the final origin
            # back to the first would create an artificial Sep -> Feb adjacency.
            max_start = n_origins - block_length
            starts = rng.integers(0, max_start + 1, size=blocks_per_draw)
            sampled_origins = []
            for start in starts:
                sampled_origins.extend(
                    range(int(start), int(start) + block_length)
                )
            sampled_origins = sampled_origins[:n_origins]
            origin_counts = np.bincount(
                sampled_origins, minlength=n_origins
            )

            weights = cluster_counts[cluster_codes] * origin_counts[origin_codes]
            denominator = weights.sum()
            if denominator <= 0:
                mae_draws[draw_index] = np.nan
                smape_draws[draw_index] = np.nan
                continue
            mae_draws[draw_index] = np.sum(
                weights * delta_mae_rows
            ) / denominator
            smape_draws[draw_index] = np.sum(
                weights * delta_smape_rows
            ) / denominator

        valid_mae = mae_draws[np.isfinite(mae_draws)]
        valid_smape = smape_draws[np.isfinite(smape_draws)]
        output.append({
            "block_length_origins": block_length,
            "bootstrap_replicates": int(bootstrap_replicates),
            "bootstrap_seed": int(seed + block_length),
            "market_clusters": int(n_clusters),
            "market_cluster_keys": market_keys,
            "resampling_axes": [
                "source + province + market cluster (all products retained together)",
                "non-circular moving contiguous origin-month blocks",
            ],
            "delta_mae_with_minus_without_xaf_kg_ci95": (
                np.quantile(valid_mae, [0.025, 0.975]).round(3).tolist()
                if len(valid_mae) else [None, None]
            ),
            "delta_smape_with_minus_without_pct_points_ci95": (
                np.quantile(valid_smape, [0.025, 0.975]).round(3).tolist()
                if len(valid_smape) else [None, None]
            ),
        })
    return output


def _paired_t1_sensitivity(common, bootstrap_replicates=2000, seed=20261209):
    """Summarize paired OUTLIER sensitivity, with market-series cluster bootstrap."""
    series_keys = ["source", "province", "market_name", "commodity_std"]
    model_columns = {
        "deployed_hybrid_t1": ("deployed_t1_without_outliers", "deployed_t1_with_outliers"),
        "moving_average_3": ("moving_average_3_without_outliers", "moving_average_3_with_outliers"),
        "naive_last": ("naive_last_without_outliers", "naive_last_with_outliers"),
    }
    model_summaries = []
    grouped_summaries = []
    prediction_frames = []
    rng = np.random.default_rng(seed)

    for model_name, (without_col, with_col) in model_columns.items():
        actual = pd.to_numeric(common["actual"], errors="coerce")
        without = pd.to_numeric(common[without_col], errors="coerce")
        with_flags = pd.to_numeric(common[with_col], errors="coerce")
        valid = (
            np.isfinite(actual) & (actual > 0)
            & np.isfinite(without) & (without > 0)
            & np.isfinite(with_flags) & (with_flags > 0)
        )
        paired = common.loc[valid, series_keys + ["origin_month", "actual"]].copy()
        if paired.empty:
            continue

        paired["model"] = model_name
        paired["pred_without_outliers"] = without.loc[valid].to_numpy(float)
        paired["pred_with_outliers"] = with_flags.loc[valid].to_numpy(float)
        paired["abs_error_without"] = (
            paired["actual"].to_numpy(float) - paired["pred_without_outliers"].to_numpy(float)
        )
        paired["abs_error_without"] = paired["abs_error_without"].abs()
        paired["abs_error_with"] = (
            paired["actual"].to_numpy(float) - paired["pred_with_outliers"].to_numpy(float)
        )
        paired["abs_error_with"] = paired["abs_error_with"].abs()
        paired["smape_without"] = (
            200.0 * paired["abs_error_without"]
            / (paired["actual"].abs() + paired["pred_without_outliers"].abs())
        )
        paired["smape_with"] = (
            200.0 * paired["abs_error_with"]
            / (paired["actual"].abs() + paired["pred_with_outliers"].abs())
        )
        paired["delta_abs_error_with_minus_without"] = (
            paired["abs_error_with"] - paired["abs_error_without"]
        )
        paired["delta_smape_with_minus_without"] = (
            paired["smape_with"] - paired["smape_without"]
        )

        no_score = _score(paired["actual"], paired["pred_without_outliers"])
        yes_score = _score(paired["actual"], paired["pred_with_outliers"])

        clusters = (
            paired.groupby(series_keys, dropna=False)
            .agg(
                n=("actual", "size"),
                delta_abs_error_sum=("delta_abs_error_with_minus_without", "sum"),
                delta_smape_sum=("delta_smape_with_minus_without", "sum"),
            )
            .reset_index()
        )
        mae_ci = [None, None]
        smape_ci = [None, None]
        if len(clusters) and bootstrap_replicates > 0:
            draw = rng.integers(
                0, len(clusters), size=(bootstrap_replicates, len(clusters))
            )
            sampled_n = clusters["n"].to_numpy()[draw].sum(axis=1)
            mae_delta = (
                clusters["delta_abs_error_sum"].to_numpy()[draw].sum(axis=1)
                / sampled_n
            )
            smape_delta = (
                clusters["delta_smape_sum"].to_numpy()[draw].sum(axis=1)
                / sampled_n
            )
            mae_ci = np.quantile(mae_delta, [0.025, 0.975]).round(3).tolist()
            smape_ci = np.quantile(smape_delta, [0.025, 0.975]).round(3).tolist()

        two_way_bootstrap = _two_way_block_bootstrap(
            paired,
            bootstrap_replicates=bootstrap_replicates,
            seed=seed,
        )
        model_summaries.append({
            "model": model_name,
            "n": int(len(paired)),
            "series_clusters": int(len(clusters)),
            "origins": int(paired["origin_month"].nunique()),
            "without_outliers": no_score,
            "with_outliers": yes_score,
            "delta_mae_with_minus_without_xaf_kg": round(
                yes_score["mae"] - no_score["mae"], 3
            ),
            "delta_smape_with_minus_without_pct_points": round(
                yes_score["smape_pct"] - no_score["smape_pct"], 3
            ),
            "cluster_bootstrap_95pct_ci_delta_mae_xaf_kg": mae_ci,
            "cluster_bootstrap_95pct_ci_delta_smape_pct_points": smape_ci,
            "bootstrap_unit": "source + province + market + standardized product",
            "bootstrap_replicates": int(bootstrap_replicates),
            "bootstrap_seed": int(seed),
            "two_way_time_block_bootstrap": two_way_bootstrap,
        })

        for group_field in ("source", "commodity_std", "origin_month"):
            for group_value, group in paired.groupby(group_field, dropna=False):
                score_without = _score(group["actual"], group["pred_without_outliers"])
                score_with = _score(group["actual"], group["pred_with_outliers"])
                grouped_summaries.append({
                    "group_by": group_field,
                    "group": str(group_value),
                    "model": model_name,
                    "n": int(len(group)),
                    "series_clusters": int(group[series_keys].drop_duplicates().shape[0]),
                    "smape_without_outliers_pct": score_without["smape_pct"],
                    "smape_with_outliers_pct": score_with["smape_pct"],
                    "delta_smape_with_minus_without_pct_points": round(
                        score_with["smape_pct"] - score_without["smape_pct"], 3
                    ),
                    "mae_without_outliers_xaf_kg": score_without["mae"],
                    "mae_with_outliers_xaf_kg": score_with["mae"],
                    "delta_mae_with_minus_without_xaf_kg": round(
                        score_with["mae"] - score_without["mae"], 3
                    ),
                })
        prediction_frames.append(paired)

    predictions = (
        pd.concat(prediction_frames, ignore_index=True)
        if prediction_frames else pd.DataFrame()
    )
    return {
        "models": model_summaries,
        "groups": grouped_summaries,
        "interpretation": (
            "Positive delta means including OUTLIER rows increases error. "
            "Confidence intervals resample market-series clusters, not individual rows. "
            "Grouped source/product/origin summaries are exploratory and are not "
            "independent hypothesis tests."
        ),
    }, predictions


def _deployed_t1_experiment(raw, origins, include_outliers):
    """Replay deployed T+1 with a fixed evaluation truth and series universe.

    OUTLIER flags affect only the historical inputs available to the forecast.
    Actual target-month prices and the eligible series universe are held fixed
    across modes, so both forecasts are scored on identical market-month rows.
    """
    keys = ["source", "province", "market_name", "commodity_std"]
    kg_all = raw[raw["unit_clean"] == "xaf/kg"].copy()

    # Fix the evaluated universe before applying the input exclusion.
    variants = (
        kg_all.groupby(keys, dropna=False)["commodity_source_label"]
        .nunique(dropna=False).rename("variant_count").reset_index()
    )
    eligible = variants[variants["variant_count"] == 1][keys]
    kg_all = kg_all.merge(eligible, on=keys, how="inner")

    actual_monthly = (
        kg_all.groupby(keys + ["year_month"], as_index=False, dropna=False)["value"]
        .mean().sort_values(keys + ["year_month"])
    )
    outputs = []
    for origin in origins:
        origin_period = pd.Period(origin, freq="M")
        target_month = origin_period + 1
        actuals = actual_monthly[
            actual_monthly["year_month"] == target_month
        ][keys + ["value"]].rename(columns={"value": "actual"})
        if actuals.empty:
            continue

        history_source = kg_all[kg_all["year_month"] <= origin_period].copy()
        if not include_outliers:
            history_source = history_source[
                history_source["is_flagged_outlier"].fillna(0).astype(int) == 0
            ]
        history = (
            history_source.groupby(keys + ["year_month"], as_index=False, dropna=False)["value"]
            .mean().sort_values(keys + ["year_month"])
        )
        if history.empty:
            continue

        _, forecasts = run_forecasting_pipeline(history)
        forecasts = forecasts[
            forecasts["forecast_month"].astype(str) == str(target_month)
        ].copy()
        part = forecasts.merge(actuals, on=keys, how="inner", validate="one_to_one")
        if part.empty:
            continue

        # Baselines use the same filtered history as the deployed forecast.
        part["origin_month"] = str(origin_period)
        part["horizon"] = 1
        part["deployed_t1"] = part["forecast_t1"]
        part["naive_last"] = part["value"]
        part["moving_average_3"] = part[["value", "lag_1", "lag_2"]].mean(axis=1)
        outputs.append(part[[
            "source", "province", "market_name", "commodity_std",
            "origin_month", "horizon", "actual", "deployed_t1",
            "naive_last", "moving_average_3",
        ]])

    if not outputs:
        return pd.DataFrame()
    scored = pd.concat(outputs, ignore_index=True)
    return scored


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--max-horizon", type=int, default=8)
    parser.add_argument("--origins", type=int, default=8)
    parser.add_argument("--min-history", type=int, default=18)
    parser.add_argument("--min-train-rows", type=int, default=100)
    parser.add_argument("--output-dir", default="reports/forecast_t1_logratio")
    args = parser.parse_args()

    raw = base._load_all_market_units()
    raw["value"] = pd.to_numeric(raw["value"], errors="coerce")
    raw["unit_clean"] = raw["unit_clean"].astype(str).str.strip().str.lower()
    raw["commodity_key"] = raw["commodity_std"].map(base.normalize_product)
    raw["commodity_variant_key"] = raw["commodity_source_label"].map(base.normalize_product)
    raw["product_family"] = raw["commodity_key"].map(base.classify_family)
    raw = raw.dropna(subset=base.SERIES_KEYS + ["year_month", "value"])
    raw = raw[(raw["commodity_key"] != "") & (raw["commodity_variant_key"] != "")]
    raw = raw[raw["value"] > 0].copy()

    all_results = []
    summaries = []
    t1_origins = []
    rolling_origins_by_mode = {}
    latest = raw["year_month"].max()
    for include_outliers in (False, True):
        mode = "with_outliers" if include_outliers else "without_outliers"
        frame = raw.copy()
        if not include_outliers:
            frame = frame[frame["is_flagged_outlier"].fillna(0).astype(int) == 0]
        samples = base._build_samples(frame, args.max_horizon, args.min_history)
        origins = _origins(samples, latest, args.max_horizon, args.origins)
        rolling_origins_by_mode[mode] = origins
        ml = _logratio_experiment(samples, origins, args)
        if not ml.empty:
            ml["outlier_mode"] = mode
            all_results.append(ml)
            for (unit, horizon, model), group in ml.groupby(
                ["unit_clean", "horizon", "model"], sort=True
            ):
                # Report the full eligible sample for non-seasonal models.
                # The seasonal baseline is meaningful only on rows with an
                # actual observation 12 months earlier.
                if model != "seasonal_naive_12":
                    summaries.append({
                        "outlier_mode": mode,
                        "unit": str(unit),
                        "horizon": int(horizon),
                        "model": model,
                        "sample_scope": "all_eligible",
                        **_score(group["actual"], group["predicted"]),
                        "origins": int(group["origin_month"].nunique()),
                    })
                matched = group[group["baseline_seasonal"].notna()]
                if not matched.empty:
                    summaries.append({
                        "outlier_mode": mode,
                        "unit": str(unit),
                        "horizon": int(horizon),
                        "model": model,
                        "sample_scope": "same_rows_with_observed_12m_comparator",
                        **_score(matched["actual"], matched["predicted"]),
                        "origins": int(matched["origin_month"].nunique()),
                    })
        if not include_outliers:
            t1_origins = origins

    # Replay T+1 in both modes. Intersect predictions by exact series/origin
    # before scoring so a series missing from either mode cannot bias the result.
    t1_modes = {}
    for include_outliers in (False, True):
        mode = "with_outliers" if include_outliers else "without_outliers"
        t1_modes[mode] = _deployed_t1_experiment(raw, t1_origins, include_outliers)

    join_keys = [
        "source", "province", "market_name", "commodity_std", "origin_month",
        "horizon", "actual",
    ]
    no_outliers = t1_modes["without_outliers"]
    with_outliers = t1_modes["with_outliers"]
    t1_sensitivity = {"models": [], "groups": []}
    t1_sensitivity_predictions = pd.DataFrame()
    if not no_outliers.empty and not with_outliers.empty:
        common = no_outliers.merge(
            with_outliers,
            on=join_keys,
            how="inner",
            suffixes=("_without_outliers", "_with_outliers"),
            validate="one_to_one",
        )
        for mode in ("without_outliers", "with_outliers"):
            for col, model_name in (
                ("deployed_t1", "deployed_hybrid_t1"),
                ("moving_average_3", "moving_average_3"),
                ("naive_last", "naive_last"),
            ):
                values = common[f"{col}_{mode}"]
                summaries.append({
                    "outlier_mode": mode,
                    "unit": "xaf/kg",
                    "horizon": 1,
                    "model": model_name,
                    **_score(common["actual"], values),
                    "origins": int(common["origin_month"].nunique()),
                    "evaluated_rows": int(len(common)),
                    "scope": "strict intersection: same series, origins and unfiltered actual target prices in both OUTLIER modes",
                })
        t1_sensitivity, t1_sensitivity_predictions = _paired_t1_sensitivity(common)

    output = Path(args.output_dir)
    output.mkdir(parents=True, exist_ok=True)
    report = {
        "status": "completed",
        "read_only": True,
        "latest_observation_month": str(latest),
        "source_rows": int(len(raw)),
        "flagged_outlier_rows": int(raw["is_flagged_outlier"].fillna(0).astype(int).sum()),
        "rolling_origins": t1_origins,
        "rolling_origins_by_outlier_mode": rolling_origins_by_mode,
        "outlier_modes": ["without_outliers", "with_outliers"],
        "deployed_t1_scope": (
            "XAF/kg only; production loader filters xaf/kg. Both OUTLIER modes use "
            "the same origins, single-variant series universe, and unfiltered actual "
            "target-month prices; only historical forecast inputs differ."
        ),
        "metrics": summaries,
        "t1_outlier_sensitivity": t1_sensitivity,
        "limitations": [
            "T+1 replay uses the deployed run_forecasting_pipeline implementation unchanged.",
            "The deployed T+1 loader is XAF/kg only; no deployed T+1 comparison exists for xaf/l, xaf/ea or xaf/head.",
            "The T+1 OUTLIER sensitivity uses the same origins, single-variant series universe, and actual target-month prices in both modes; OUTLIER flags affect only historical forecast inputs.",
            "Seasonal-naive metrics and the matched-sample ML/MA3 comparisons use only rows with an observed value 12 months before the target; full-sample metrics are reported separately.",
            "The log-ratio models are research-only and do not modify the deployed model.",
            "The outlier flag is consumed from notes_publiques; this experiment does not infer how FreeData.td generated it.",
        ],
    }
    (output / "forecast_t1_logratio_report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    if not t1_sensitivity_predictions.empty:
        t1_sensitivity_predictions.to_csv(
            output / "forecast_t1_outlier_sensitivity_predictions.csv", index=False
        )
    if all_results:
        pd.concat(all_results, ignore_index=True).to_csv(
            output / "forecast_logratio_predictions.csv", index=False
        )
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
