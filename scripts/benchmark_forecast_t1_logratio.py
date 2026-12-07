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
    latest = raw["year_month"].max()
    for include_outliers in (False, True):
        mode = "with_outliers" if include_outliers else "without_outliers"
        frame = raw.copy()
        if not include_outliers:
            frame = frame[frame["is_flagged_outlier"].fillna(0).astype(int) == 0]
        samples = base._build_samples(frame, args.max_horizon, args.min_history)
        origins = _origins(samples, latest, args.max_horizon, args.origins)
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

    output = Path(args.output_dir)
    output.mkdir(parents=True, exist_ok=True)
    report = {
        "status": "completed",
        "read_only": True,
        "latest_observation_month": str(latest),
        "source_rows": int(len(raw)),
        "flagged_outlier_rows": int(raw["is_flagged_outlier"].fillna(0).astype(int).sum()),
        "rolling_origins": origins,
        "outlier_modes": ["without_outliers", "with_outliers"],
        "deployed_t1_scope": (
            "XAF/kg only; production loader filters xaf/kg. Both OUTLIER modes use "
            "the same origins, single-variant series universe, and unfiltered actual "
            "target-month prices; only historical forecast inputs differ."
        ),
        "metrics": summaries,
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
    if all_results:
        pd.concat(all_results, ignore_index=True).to_csv(
            output / "forecast_logratio_predictions.csv", index=False
        )
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
