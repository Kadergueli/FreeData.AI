"""Offline rolling-origin benchmark for 1–8 month market-price forecasts.

READ-ONLY: loads public.v_clean_markets through the existing Supabase REST reader.
It never writes to Supabase, the model registry, Gold tables, Render, or Firebase.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingRegressor
from sklearn.impute import SimpleImputer
from sklearn.linear_model import Ridge
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

KEYS = ["source", "province", "market_name", "commodity_std", "commodity_source_label", "unit_clean"]
NUMERIC = [
    "horizon", "month_sin", "month_cos",
    "lag_1", "lag_2", "lag_3", "lag_6", "lag_12",
    "mean_3", "mean_6", "mean_12", "std_3",
]
CATEGORICAL = ["source", "province", "market_name", "commodity_std", "commodity_source_label", "unit_clean"]


def _metrics(actual: pd.Series, predicted: pd.Series) -> dict[str, float]:
    a = actual.to_numpy(dtype=float)
    p = predicted.to_numpy(dtype=float)
    err = a - p
    smape = np.mean(200.0 * np.abs(err) / np.maximum(np.abs(a) + np.abs(p), 1e-8))
    return {
        "n": int(len(a)),
        "mae_xaf_kg": round(float(np.mean(np.abs(err))), 3),
        "rmse_xaf_kg": round(float(np.sqrt(np.mean(err ** 2))), 3),
        "smape_pct": round(float(smape), 3),
    }


def _build_samples(df: pd.DataFrame, max_horizon: int, min_history: int) -> pd.DataFrame:
    records: list[dict[str, Any]] = []
    for key, group in df.groupby(KEYS, dropna=False, sort=False):
        monthly = group.groupby("year_month")["value"].median().sort_index()
        if len(monthly) < min_history:
            continue
        first, last = monthly.index.min(), monthly.index.max()
        calendar = pd.period_range(first, last, freq="M")
        values = monthly.reindex(calendar).astype(float)
        for origin_idx in range(min_history - 1, len(calendar)):
            current = values.iloc[origin_idx]
            if not np.isfinite(current):
                continue
            # A forecast origin must have an actual observation for that month.
            history = values.iloc[: origin_idx + 1]
            if history.notna().sum() < min_history:
                continue
            recent = history.dropna()
            if recent.empty or recent.index[-1] != calendar[origin_idx]:
                continue
            month = calendar[origin_idx].month
            features = {
                "origin_month": str(calendar[origin_idx]),
                "month_sin": float(np.sin(2 * np.pi * month / 12)),
                "month_cos": float(np.cos(2 * np.pi * month / 12)),
                "lag_1": float(current),
                "lag_2": float(values.iloc[origin_idx - 1]) if origin_idx >= 1 and pd.notna(values.iloc[origin_idx - 1]) else np.nan,
                "lag_3": float(values.iloc[origin_idx - 2]) if origin_idx >= 2 and pd.notna(values.iloc[origin_idx - 2]) else np.nan,
                "lag_6": float(values.iloc[origin_idx - 5]) if origin_idx >= 5 and pd.notna(values.iloc[origin_idx - 5]) else np.nan,
                "lag_12": float(values.iloc[origin_idx - 11]) if origin_idx >= 11 and pd.notna(values.iloc[origin_idx - 11]) else np.nan,
                "mean_3": float(recent.tail(3).mean()),
                "mean_6": float(recent.tail(6).mean()),
                "mean_12": float(recent.tail(12).mean()),
                "std_3": float(recent.tail(3).std(ddof=0)) if len(recent.tail(3)) > 1 else 0.0,
            }
            for horizon in range(1, max_horizon + 1):
                target_idx = origin_idx + horizon
                if target_idx >= len(calendar):
                    break
                target = values.iloc[target_idx]
                if pd.isna(target) or not np.isfinite(target) or target <= 0:
                    continue
                row = dict(zip(KEYS, key))
                row.update(features)
                row["horizon"] = horizon
                row["target_month"] = str(calendar[target_idx])
                row["actual"] = float(target)
                row["baseline_last"] = float(current)
                row["baseline_ma3"] = features["mean_3"]
                seasonal_idx = target_idx - 12
                seasonal_value = values.iloc[seasonal_idx] if seasonal_idx >= 0 else np.nan
                row["baseline_seasonal"] = (
                    float(seasonal_value)
                    if pd.notna(seasonal_value) and np.isfinite(seasonal_value)
                    else float(current)
                )
                records.append(row)
    return pd.DataFrame.from_records(records)


def _pipeline(estimator: Any, *, scale: bool) -> Pipeline:
    numeric_steps = [("imputer", SimpleImputer(strategy="median"))]
    if scale:
        numeric_steps.append(("scale", StandardScaler()))
    numeric = Pipeline(numeric_steps)
    categorical = Pipeline([
        ("imputer", SimpleImputer(strategy="most_frequent")),
        ("onehot", OneHotEncoder(handle_unknown="ignore", sparse_output=False)),
    ])
    prep = ColumnTransformer([
        ("num", numeric, NUMERIC),
        ("cat", categorical, CATEGORICAL),
    ])
    return Pipeline([("prep", prep), ("model", estimator)])


def _load_all_market_units() -> pd.DataFrame:
    """Read all measurement units directly from the clean view for research only.

    The production loader intentionally restricts its output to XAF/kg. This
    research reader is isolated from that loader and performs GET requests only.
    """
    import requests
    from src.config import settings

    if not settings.supabase_url or not settings.read_key:
        raise RuntimeError("SUPABASE_URL and a read-capable Supabase key are required.")

    endpoint = f"{settings.supabase_url.rstrip('/')}/rest/v1/v_clean_markets"
    headers = {
        "apikey": settings.read_key,
        "Authorization": f"Bearer {settings.read_key}",
        "Accept": "application/json",
    }
    fields = [
        "id", "month_date", "source", "province", "market_name",
        "commodity_source_label", "commodity_std", "price_value",
        "unit_clean", "is_flagged_outlier",
    ]
    rows: list[dict[str, Any]] = []
    offset = 0
    batch_size = 1000
    while True:
        params = {
            "select": ",".join(fields),
            "order": "id.asc",
            "limit": batch_size,
            "offset": offset,
        }
        response = requests.get(endpoint, headers=headers, params=params, timeout=45)
        if response.status_code >= 400 and "commodity_source_label" in response.text:
            # Compatibility with a legacy view; preserve the standardized label
            # as a fallback but mark that original source labels were unavailable.
            fields.remove("commodity_source_label")
            params["select"] = ",".join(fields)
            response = requests.get(endpoint, headers=headers, params=params, timeout=45)
        response.raise_for_status()
        batch = response.json()
        if not batch:
            break
        rows.extend(batch)
        if len(batch) < batch_size:
            break
        offset += batch_size

    if not rows:
        raise RuntimeError("Supabase returned no market observations.")
    frame = pd.DataFrame(rows).rename(columns={"price_value": "value"})
    if "commodity_source_label" not in frame.columns:
        frame["commodity_source_label"] = frame["commodity_std"]
    frame["year_month"] = pd.to_datetime(frame["month_date"]).dt.to_period("M")
    return frame


def run(args: argparse.Namespace) -> dict[str, Any]:
    raw = _load_all_market_units()
    if raw.empty:
        raise RuntimeError("Supabase returned no eligible market observations.")
    df = raw.copy()
    if "value" not in df.columns and "price_value" in df.columns:
        df = df.rename(columns={"price_value": "value"})
    df["value"] = pd.to_numeric(df["value"], errors="coerce")
    df = df.dropna(subset=KEYS + ["year_month", "value"])
    df = df[(df["value"] > 0) & (df["is_flagged_outlier"].fillna(0).astype(int) == 0)]
    if df.empty:
        raise RuntimeError("No positive, non-flagged observations remain.")
    df["unit_clean"] = df["unit_clean"].astype(str).str.strip().str.lower()

    samples = _build_samples(df, args.max_horizon, args.min_history)
    if samples.empty:
        raise RuntimeError("No eligible forecast samples; check history thresholds.")

    max_month = max(pd.Period(x, freq="M") for x in df["year_month"].astype(str))
    candidate_origins = sorted(samples["origin_month"].unique())
    eligible_origins = [
        x for x in candidate_origins
        if pd.Period(x, freq="M") >= max_month - args.max_horizon
        and pd.Period(x, freq="M") < max_month
    ][-args.origins:]
    if not eligible_origins:
        raise RuntimeError("No rolling-origin test months found.")

    predictions: list[pd.DataFrame] = []
    model_names = ["ridge", "hist_gradient_boosting"]
    for origin in eligible_origins:
        origin_period = pd.Period(origin, freq="M")
        train_all = samples[
            (samples["origin_month"] < origin)
            & (samples["target_month"].map(lambda x: pd.Period(x, freq="M")) <= origin_period)
        ].copy()
        test_all = samples[samples["origin_month"] == origin].copy()
        if train_all.empty or test_all.empty:
            continue

        # Train and score each measurement unit independently. XAF/kg, XAF/l,
        # XAF/head and XAF/ea are different populations and must never share
        # a target scale or be collapsed into one training pool.
        for unit in sorted(test_all["unit_clean"].dropna().unique()):
            train = train_all[train_all["unit_clean"] == unit].copy()
            test = test_all[test_all["unit_clean"] == unit].copy()
            if len(train) < args.min_train_rows or test.empty:
                continue

            x_train, y_train = train[NUMERIC + CATEGORICAL], train["actual"]
            x_test = test[NUMERIC + CATEGORICAL]
            models = {
                "ridge": _pipeline(Ridge(alpha=25.0), scale=True),
                "hist_gradient_boosting": _pipeline(
                    HistGradientBoostingRegressor(
                        max_iter=120, max_leaf_nodes=15, learning_rate=0.06,
                        l2_regularization=2.0, random_state=42,
                    ),
                    scale=False,
                ),
            }
            for name, model in models.items():
                model.fit(x_train, y_train)
                pred = np.maximum(0.01, model.predict(x_test))
                part = test[KEYS + ["origin_month", "target_month", "horizon", "actual"]].copy()
                part["model"] = name
                part["predicted"] = pred
                predictions.append(part)

            for col, name in [
                ("baseline_last", "naive_last"),
                ("baseline_ma3", "moving_average_3"),
                ("baseline_seasonal", "seasonal_naive_12"),
            ]:
                part = test[KEYS + ["origin_month", "target_month", "horizon", "actual"]].copy()
                part["model"] = name
                part["predicted"] = np.maximum(0.01, test[col].to_numpy(dtype=float))
                predictions.append(part)

    if not predictions:
        raise RuntimeError("No origins had enough leakage-safe training rows.")
    pred = pd.concat(predictions, ignore_index=True)
    pred["abs_error"] = (pred["actual"] - pred["predicted"]).abs()
    pred["smape_pct"] = (
        200 * pred["abs_error"] / (pred["actual"].abs() + pred["predicted"].abs()).clip(lower=1e-8)
    )

    unit_coverage = []
    for unit, group in df.groupby("unit_clean", dropna=False, sort=True):
        series_count = group[KEYS].drop_duplicates().shape[0]
        unit_coverage.append({
            "unit": str(unit),
            "rows": int(len(group)),
            "products": int(group["commodity_std"].nunique()),
            "source_product_labels": int(group["commodity_source_label"].nunique()),
            "series_count": int(series_count),
            "first_month": str(group["year_month"].min()),
            "last_month": str(group["year_month"].max()),
        })

    by_unit_horizon = []
    for (unit, h, model), group in pred.groupby(["unit_clean", "horizon", "model"], sort=True):
        by_unit_horizon.append({
            "unit": str(unit), "horizon_months": int(h), "model": model,
            **_metrics(group["actual"], group["predicted"]),
        })
    by_product = []
    for (unit, commodity, label, h, model), group in pred.groupby(
        ["unit_clean", "commodity_std", "commodity_source_label", "horizon", "model"], sort=True
    ):
        if len(group) >= args.min_product_predictions:
            by_product.append({
                "unit": str(unit), "commodity": str(commodity), "source_product_label": str(label),
                "horizon_months": int(h), "model": model,
                **_metrics(group["actual"], group["predicted"]),
            })

    report = {
        "status": "completed",
        "read_only": True,
        "source": "public.v_clean_markets via Supabase REST",
        "unit_coverage": unit_coverage,
        "units_benchmarked": sorted(pred["unit_clean"].dropna().unique().tolist()),
        "latest_observation_month": str(max_month),
        "rows_loaded_after_filters": int(len(df)),
        "eligible_supervised_rows": int(len(samples)),
        "rolling_origins_tested": eligible_origins,
        "horizon_months": args.max_horizon,
        "minimum_history_months": args.min_history,
        "models": model_names + ["naive_last", "moving_average_3", "seasonal_naive_12"],
        "metrics_by_unit_horizon": by_unit_horizon,
        "metrics_by_product_and_unit": by_product,
        "limitations": [
            "Direct multi-horizon pooled benchmark; not a production model.",
            "Only observed target months are scored; missing months are not imputed as actuals.",
            "Origin coverage differs by horizon because later horizons have fewer observed targets.",
            "Source, source product label, market, province, standardized commodity and measurement unit define separate series.",
            "Each measurement unit is trained and evaluated independently; unlike units are never pooled.",
            "Only units with enough historical training rows are benchmarked; short-history unit families remain excluded.",
            "Prediction intervals are not calibrated by this benchmark.",
        ],
    }
    Path(args.output_dir).mkdir(parents=True, exist_ok=True)
    Path(args.output_dir, "forecast_horizon_benchmark.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    pred.to_csv(Path(args.output_dir, "forecast_horizon_predictions.csv"), index=False)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--max-horizon", type=int, default=8)
    parser.add_argument("--origins", type=int, default=8)
    parser.add_argument("--min-history", type=int, default=18)
    parser.add_argument("--min-train-rows", type=int, default=100)
    parser.add_argument("--min-product-predictions", type=int, default=20)
    parser.add_argument("--output-dir", default="reports/forecast_horizon_benchmark")
    args = parser.parse_args()
    report = run(args)
    print(json.dumps({
        "status": report["status"],
        "latest_observation_month": report["latest_observation_month"],
        "rows_loaded_after_filters": report["rows_loaded_after_filters"],
        "eligible_supervised_rows": report["eligible_supervised_rows"],
        "rolling_origins_tested": report["rolling_origins_tested"],
        "units_benchmarked": report["units_benchmarked"],
        "metrics_by_unit_horizon": report["metrics_by_unit_horizon"],
    }, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
