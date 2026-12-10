"""Read-only, grouped rolling-origin benchmark for 1–8 month market forecasts.

Research-only reader: GETs indexed public.table_public partitions and mirrors public.v_clean_markets; never writes to Supabase,
the production model registry, Gold tables, Render, or Firebase.
"""
from __future__ import annotations

import argparse
import json
import re
import time
from pathlib import Path
from typing import Any

import numpy as np
import pandas as pd
# Taxonomy is versioned independently from this benchmark.
TAXONOMY_PATH = Path(__file__).resolve().parents[1] / "config" / "market_product_taxonomy.json"
TAXONOMY = json.loads(TAXONOMY_PATH.read_text(encoding="utf-8"))
SERIES_KEYS = ["source", "province", "market_name", "commodity_key", "commodity_variant_key", "unit_clean"]
NUMERIC = [
    "horizon", "month_sin", "month_cos", "price_at_origin",
    "lag_1", "lag_2", "lag_3", "lag_6", "lag_12",
    "mean_3", "mean_6", "mean_12", "std_3",
    "coverage_3", "coverage_6", "coverage_12",
]
CATEGORICAL = [
    "source", "province", "market_name", "product_family",
    "commodity_key", "commodity_variant_key", "unit_clean",
]
TRANSIENT_HTTP = {408, 425, 429, 500, 502, 503, 504}


def normalize_product(value: Any) -> str:
    """Conservative canonical key: lowercase + whitespace only, no fuzzy merges."""
    if pd.isna(value):
        return ""
    return re.sub(r"\s+", " ", str(value).strip().casefold())


def classify_family(product_key: str) -> str:
    """Use ordered, versioned rules; unknown labels remain unclassified."""
    for family in TAXONOMY["families"]:
        if any(keyword in product_key for keyword in family["keywords"]):
            return family["name"]
    return TAXONOMY["unclassified_family"]

def _metrics(actual: pd.Series, predicted: pd.Series) -> dict[str, float]:
    a = actual.to_numpy(dtype=float)
    p = predicted.to_numpy(dtype=float)
    valid = np.isfinite(a) & np.isfinite(p) & (a > 0) & (p > 0)
    a, p = a[valid], p[valid]
    if not len(a):
        return {
            "n": 0, "mae_native_unit": None, "rmse_native_unit": None,
            "smape_pct": None, "smape_median_pct": None,
            "smape_p90_pct": None, "wape_pct": None,
        }
    err = a - p
    smape_values = 200.0 * np.abs(err) / np.maximum(np.abs(a) + np.abs(p), 1e-8)
    smape = float(np.mean(smape_values))
    return {
        "n": int(len(a)),
        # MAE/RMSE are expressed in the row's native unit. Never compare them
        # across xaf/kg, xaf/l, xaf/ea or xaf/head.
        "mae_native_unit": round(float(np.mean(np.abs(err))), 3),
        "rmse_native_unit": round(float(np.sqrt(np.mean(err ** 2))), 3),
        "smape_pct": round(smape, 3),
        "smape_median_pct": round(float(np.median(smape_values)), 3),
        "smape_p90_pct": round(float(np.quantile(smape_values, 0.90)), 3),
        "wape_pct": round(float(100.0 * np.abs(err).sum() / max(np.abs(a).sum(), 1e-8)), 3),
    }


def _add_rolling_residual_intervals(
    predictions: pd.DataFrame,
    *,
    level: float = 0.80,
    min_calibration_errors: int = 30,
) -> pd.DataFrame:
    """Build empirical intervals using only errors from strictly earlier origins.

    These are rolling-origin residual intervals, not a formal guarantee under
    non-stationary time series. Coverage is measured on later held-out origins.
    """
    result = predictions.copy()
    result["interval_lower"] = np.nan
    result["interval_upper"] = np.nan
    result["calibration_n"] = 0
    keys = ["unit_clean", "product_family", "horizon", "model"]
    for _, group in result.groupby(keys, sort=False, dropna=False):
        past_errors: list[float] = []
        for origin in sorted(group["origin_month"].unique()):
            current_idx = group.index[group["origin_month"] == origin]
            n_calibration = len(past_errors)
            if n_calibration >= min_calibration_errors:
                # Finite-sample upper order statistic, using no current-origin labels.
                quantile_level = min(1.0, np.ceil((n_calibration + 1) * level) / n_calibration)
                radius = float(np.quantile(past_errors, quantile_level, method="higher"))
                point = result.loc[current_idx, "predicted"].astype(float)
                result.loc[current_idx, "interval_lower"] = (point - radius).clip(lower=0.0)
                result.loc[current_idx, "interval_upper"] = point + radius
                result.loc[current_idx, "calibration_n"] = n_calibration
            # Only after scoring this origin do its residuals enter calibration.
            observed_errors = group.loc[
                group["origin_month"] == origin, "abs_error"
            ].to_numpy(dtype=float)
            past_errors.extend(observed_errors[np.isfinite(observed_errors)].tolist())
    return result


def _interval_publication_gate(
    expected_groups: set[tuple[str, int]],
    expected_family_groups: set[tuple[str, str, int]],
    unit_metrics: list[dict[str, Any]],
    family_metrics: list[dict[str, Any]],
    origin_metrics: list[dict[str, Any]],
    family_origin_metrics: list[dict[str, Any]],
    *,
    min_test_predictions: int,
    min_calibrated_origins: int,
    target_level: float,
    tolerance_pct: float,
) -> dict[str, Any]:
    """Fail closed on missing unit/family groups and unstable origin coverage."""
    threshold = target_level * 100 - tolerance_pct
    available_groups = {
        (item["unit"], item["horizon_months"])
        for item in unit_metrics
        if item["model"] == "moving_average_3" and item["n"] >= min_test_predictions
    }
    missing_groups = sorted(expected_groups - available_groups)
    available_family_groups = {
        (item["unit"], item["family"], item["horizon_months"])
        for item in family_metrics
        if item["model"] == "moving_average_3" and item["n"] >= min_test_predictions
    }
    missing_family_groups = sorted(expected_family_groups - available_family_groups)
    family_origin_counts: dict[tuple[str, str, int], set[str]] = {}
    for item in family_origin_metrics:
        if item["model"] != "moving_average_3" or item["n"] < min_test_predictions:
            continue
        key = (item["unit"], item["family"], item["horizon_months"])
        family_origin_counts.setdefault(key, set()).add(item["origin_month"])
    insufficient_family_origins = sorted(
        key for key in expected_family_groups
        if len(family_origin_counts.get(key, set())) < min_calibrated_origins
    )
    unit_undercoverage = any(
        item["model"] == "moving_average_3"
        and item["n"] >= min_test_predictions
        and item["empirical_coverage_pct"] < threshold
        for item in unit_metrics
    )
    family_undercoverage = any(
        item["model"] == "moving_average_3"
        and item["n"] >= min_test_predictions
        and item["empirical_coverage_pct"] < threshold
        for item in family_metrics
    )
    origin_undercoverage = any(
        item["model"] == "moving_average_3"
        and item["n"] >= min_test_predictions
        and item["empirical_coverage_pct"] < threshold
        for item in origin_metrics
    )
    family_origin_undercoverage = any(
        item["model"] == "moving_average_3"
        and item["n"] >= min_test_predictions
        and item["empirical_coverage_pct"] < threshold
        for item in family_origin_metrics
    )
    return {
        "missing_groups": missing_groups,
        "missing_family_groups": missing_family_groups,
        "insufficient_family_origins": [list(x) for x in insufficient_family_origins],
        "unit_undercoverage": unit_undercoverage,
        "family_undercoverage": family_undercoverage,
        "origin_undercoverage": origin_undercoverage,
        "family_origin_undercoverage": family_origin_undercoverage,
        "publishable": bool(
            expected_groups and not missing_groups and not missing_family_groups
            and not insufficient_family_origins and not unit_undercoverage
            and not family_undercoverage and not origin_undercoverage
            and not family_origin_undercoverage
        ),
    }


def _calendar_stats(values: pd.Series, end_idx: int, window: int) -> tuple[float, float, int]:
    start = max(0, end_idx - window + 1)
    window_values = values.iloc[start:end_idx + 1]
    observed = window_values.dropna()
    coverage = int(observed.size)
    mean = float(observed.mean()) if coverage else np.nan
    return mean, coverage / float(window), coverage


def _build_samples(df: pd.DataFrame, max_horizon: int, min_history: int) -> pd.DataFrame:
    records: list[dict[str, Any]] = []
    for key, group in df.groupby(SERIES_KEYS, dropna=False, sort=False):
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
            history = values.iloc[:origin_idx + 1]
            if int(history.notna().sum()) < min_history:
                continue
            month = calendar[origin_idx].month
            mean3, cov3, n3 = _calendar_stats(values, origin_idx, 3)
            mean6, cov6, n6 = _calendar_stats(values, origin_idx, 6)
            mean12, cov12, n12 = _calendar_stats(values, origin_idx, 12)
            def lag(k: int) -> float:
                idx = origin_idx - k
                return float(values.iloc[idx]) if idx >= 0 and pd.notna(values.iloc[idx]) else np.nan

            features = {
                "origin_month": str(calendar[origin_idx]),
                "month_sin": float(np.sin(2 * np.pi * month / 12)),
                "month_cos": float(np.cos(2 * np.pi * month / 12)),
                "price_at_origin": float(current),
                # lag_1 means previous calendar month; current is explicit above.
                "lag_1": lag(1), "lag_2": lag(2), "lag_3": lag(3),
                "lag_6": lag(6), "lag_12": lag(12),
                "mean_3": mean3, "mean_6": mean6, "mean_12": mean12,
                "std_3": float(values.iloc[max(0, origin_idx - 2):origin_idx + 1].dropna().std(ddof=0))
                         if n3 > 1 else np.nan,
                "coverage_3": cov3, "coverage_6": cov6, "coverage_12": cov12,
            }
            for horizon in range(1, max_horizon + 1):
                target_idx = origin_idx + horizon
                if target_idx >= len(calendar):
                    break
                target = values.iloc[target_idx]
                if pd.isna(target) or not np.isfinite(target) or target <= 0:
                    continue
                row = dict(zip(SERIES_KEYS, key))
                row["product_family"] = classify_family(row["commodity_key"])
                row.update(features)
                row["horizon"] = horizon
                row["target_month"] = str(calendar[target_idx])
                row["actual"] = float(target)
                row["baseline_last"] = float(current)
                row["baseline_ma3"] = mean3 if np.isfinite(mean3) else float(current)
                seasonal_idx = target_idx - 12
                seasonal_value = values.iloc[seasonal_idx] if seasonal_idx >= 0 else np.nan
                # Seasonal-naive is defined only when the same series has
                # an observed value 12 calendar months before the target.
                # Never substitute naive-last for a missing seasonal observation.
                row["baseline_seasonal"] = (
                    float(seasonal_value)
                    if pd.notna(seasonal_value) and np.isfinite(seasonal_value)
                    else np.nan
                )
                records.append(row)
    return pd.DataFrame.from_records(records)


def _pipeline(estimator: Any, *, scale: bool):
    # Keep sklearn optional for taxonomy/feature unit tests in the base test suite.
    from sklearn.compose import ColumnTransformer
    from sklearn.impute import SimpleImputer
    from sklearn.pipeline import Pipeline
    from sklearn.preprocessing import OneHotEncoder, StandardScaler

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


def _transform_market_rows(raw_rows: list[dict[str, Any]]) -> pd.DataFrame:
    """Mirror public.v_clean_markets transformations from its base source rows."""
    records: list[dict[str, Any]] = []
    for row in raw_rows:
        if row.get("valeur") is None:
            continue
        source = row.get("source_api")
        indicator_value = row.get("indicateur")
        indicator = str(indicator_value) if indicator_value is not None else None
        region_value = row.get("region")
        region = str(region_value) if region_value is not None else None
        raw_unit_value = row.get("unite")
        raw_unit = str(raw_unit_value).strip().lower() if raw_unit_value is not None else None
        raw_value = float(row["valeur"])

        is_flagged = 1 if "OUTLIER" in str(row.get("notes_publiques") or "") else 0
        if raw_unit == "xaf/500_g":
            price_value, unit_clean = raw_value * 2.0, "xaf/kg"
        elif raw_unit == "xaf/400_g":
            price_value, unit_clean = raw_value * 2.5, "xaf/kg"
        else:
            price_value, unit_clean = raw_value, raw_unit

        if source == "WFP":
            match = re.search(r"\(([^()]+)\)$", region or "")
            province = match.group(1) if match else None
            market_name = re.sub(r"\s*\([^()]+\)$", "", region) if region is not None else None
            raw_commodity = re.sub(r"\s+retail price \(WFP\)$", "", indicator) if indicator is not None else None
            if raw_commodity == "Sorghum":
                raw_commodity = "Sorghum (red)"
        else:
            province = region
            fews_match = re.match(
                r"^(.*?)\s+price\s+\(retail\)(?:\s+-\s+(.*))?$",
                indicator or "",
            )
            raw_commodity = fews_match.group(1) if fews_match else None
            market_name = (
                fews_match.group(2).strip()
                if fews_match and fews_match.group(2)
                else (f"{region} (Agrégé)" if region is not None else None)
            )

        commodity_std = {
            "Millet (Pearl)": "Millet",
            "Sorghum (Red)": "Sorghum (red)",
            "Rice (5% Broken)": "Rice (imported)",
        }.get(raw_commodity, raw_commodity)
        date_period = pd.Period(pd.to_datetime(row["date_reference"]), freq="M")
        records.append({
            "id": int(row["id"]),
            "month_date": date_period.start_time.date(),
            "source": source,
            "province": province,
            "market_name": market_name,
            "commodity_source_label": raw_commodity,
            "commodity_std": commodity_std,
            "value": price_value,
            "unit_clean": unit_clean,
            "is_flagged_outlier": is_flagged,
        })
    if not records:
        raise RuntimeError("No market rows were returned from the source table.")
    frame = pd.DataFrame.from_records(records)
    frame["year_month"] = pd.to_datetime(frame["month_date"]).dt.to_period("M")
    return frame


def _load_all_market_units() -> pd.DataFrame:
    """Read indexed base-table partitions and reproduce the clean-view mapping.

    Directly filtering v_clean_markets caused PostgreSQL SQLSTATE 57014
    (statement timeout) because month_date is computed in the view. The base
    table has an index on (secteur, source_api, date_reference, ...), so this
    reader filters date_reference before applying Python transformations.
    All requests are GET-only.
    """
    import requests
    from datetime import timedelta
    from src.config import settings

    if not settings.supabase_url or not settings.read_key:
        raise RuntimeError("SUPABASE_URL and a read-capable Supabase key are required.")

    endpoint = f"{settings.supabase_url.rstrip('/')}/rest/v1/table_public"
    headers = {
        "apikey": settings.read_key,
        "Authorization": f"Bearer {settings.read_key}",
        "Accept": "application/json",
    }
    fields = [
        "id", "date_reference", "source_api", "indicateur", "region",
        "valeur", "unite", "notes_publiques",
    ]
    batch_size = 250

    def get_json(params: dict[str, Any]) -> list[dict[str, Any]]:
        for attempt in range(4):
            try:
                response = requests.get(endpoint, headers=headers, params=params, timeout=45)
                if response.status_code in TRANSIENT_HTTP and attempt < 3:
                    time.sleep(min(2 ** attempt, 8))
                    continue
                response.raise_for_status()
                payload = response.json()
                if not isinstance(payload, list):
                    raise RuntimeError("Supabase REST returned a non-list payload.")
                return payload
            except requests.RequestException:
                if attempt == 3:
                    raise
                time.sleep(min(2 ** attempt, 8))
        raise RuntimeError("Supabase REST request exhausted retries.")

    base_filters = {
        "secteur": "eq.markets",
        "source_api": "in.(WFP,\"FEWS NET\")",
        "valeur": "not.is.null",
    }
    first_rows = get_json({
        **base_filters, "select": "date_reference",
        "order": "date_reference.asc", "limit": 1,
    })
    last_rows = get_json({
        **base_filters, "select": "date_reference",
        "order": "date_reference.desc", "limit": 1,
    })
    if not first_rows or not last_rows:
        raise RuntimeError("No WFP/FEWS NET market dates found in table_public.")
    first_month = pd.Period(pd.to_datetime(first_rows[0]["date_reference"]), freq="M")
    last_month = pd.Period(pd.to_datetime(last_rows[0]["date_reference"]), freq="M")

    def fetch_date_range(start_date: Any, end_date: Any) -> list[dict[str, Any]]:
        rows: list[dict[str, Any]] = []
        last_id = 0
        seen_ids: set[int] = set()
        while True:
            params = {
                **base_filters,
                "select": ",".join(fields),
                "and": f"(date_reference.gte.{start_date.isoformat()},date_reference.lt.{end_date.isoformat()})",
                "id": f"gt.{last_id}",
                "order": "id.asc",
                "limit": batch_size,
            }
            try:
                batch = get_json(params)
            except requests.HTTPError as exc:
                status = exc.response.status_code if exc.response is not None else None
                span_days = (end_date - start_date).days
                if status in {500, 502, 503, 504} and span_days > 1:
                    midpoint = start_date + timedelta(days=span_days // 2)
                    return (
                        fetch_date_range(start_date, midpoint)
                        + fetch_date_range(midpoint, end_date)
                    )
                raise RuntimeError(
                    f"Indexed source-table read failed for [{start_date}, {end_date}); "
                    f"last_id={last_id}"
                ) from exc

            if not batch:
                break
            ids = [int(row["id"]) for row in batch]
            if ids != sorted(ids) or ids[0] <= last_id:
                raise RuntimeError(
                    f"Keyset pagination integrity failure in [{start_date}, {end_date})."
                )
            if len(set(ids)) != len(ids) or seen_ids.intersection(ids):
                raise RuntimeError(
                    f"Duplicate ids returned in [{start_date}, {end_date})."
                )
            for row in batch:
                row_date = pd.to_datetime(row["date_reference"]).date()
                if not (start_date <= row_date < end_date):
                    raise RuntimeError("Supabase returned a row outside its requested date partition.")
            seen_ids.update(ids)
            rows.extend(batch)
            last_id = ids[-1]
            if len(batch) < batch_size:
                break
        return rows

    all_rows: list[dict[str, Any]] = []
    global_ids: set[int] = set()
    for month in pd.period_range(first_month, last_month, freq="M"):
        start_date = month.start_time.date()
        end_date = (month + 1).start_time.date()
        month_rows = fetch_date_range(start_date, end_date)
        month_ids = {int(row["id"]) for row in month_rows}
        if len(month_ids) != len(month_rows):
            raise RuntimeError(f"Duplicate ids detected inside monthly partition {month}.")
        if global_ids.intersection(month_ids):
            raise RuntimeError(f"Duplicate ids detected across monthly partition {month}.")
        global_ids.update(month_ids)
        all_rows.extend(month_rows)

    frame = _transform_market_rows(all_rows)
    if len(frame) != len(global_ids):
        raise RuntimeError("Transformed row count differs from unique source ids.")
    return frame

def run(args: argparse.Namespace) -> dict[str, Any]:
    raw = _load_all_market_units()
    df = raw.copy()
    df["value"] = pd.to_numeric(df["value"], errors="coerce")
    df["unit_clean"] = df["unit_clean"].astype(str).str.strip().str.lower()
    df["commodity_key"] = df["commodity_std"].map(normalize_product)
    df["commodity_variant_key"] = df["commodity_source_label"].map(normalize_product)
    df["product_family"] = df["commodity_key"].map(classify_family)
    df = df.dropna(subset=SERIES_KEYS + ["year_month", "value"])
    df = df[(df["commodity_key"] != "") & (df["commodity_variant_key"] != "")]
    df = df[(df["value"] > 0) & (df["is_flagged_outlier"].fillna(0).astype(int) == 0)]
    if df.empty:
        raise RuntimeError("No positive, non-flagged observations remain.")

    samples = _build_samples(df, args.max_horizon, args.min_history)
    if samples.empty:
        raise RuntimeError("No eligible forecast samples; check history thresholds.")

    max_month = max(df["year_month"])
    candidate_origins = sorted(samples["origin_month"].unique())
    eligible_origins = [
        x for x in candidate_origins
        if pd.Period(x, freq="M") >= max_month - args.max_horizon
        and pd.Period(x, freq="M") < max_month
    ][-args.origins:]
    if not eligible_origins:
        raise RuntimeError("No rolling-origin test months found.")

    from sklearn.ensemble import HistGradientBoostingRegressor
    from sklearn.linear_model import Ridge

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

        # Distinct native units are never mixed in a target pool.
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
                    ), scale=False,
                ),
            }
            for name, model in models.items():
                model.fit(x_train, y_train)
                part = test[SERIES_KEYS + ["product_family", "origin_month", "target_month", "horizon", "actual"]].copy()
                part["model"] = name
                part["seasonal_available"] = test["baseline_seasonal"].notna().to_numpy()
                part["predicted"] = np.maximum(0.01, model.predict(x_test))
                predictions.append(part)
            for col, name in [
                ("baseline_last", "naive_last"),
                ("baseline_ma3", "moving_average_3"),
                ("baseline_seasonal", "seasonal_naive_12"),
            ]:
                part = test[SERIES_KEYS + ["product_family", "origin_month", "target_month", "horizon", "actual"]].copy()
                part["model"] = name
                part["seasonal_available"] = test["baseline_seasonal"].notna().to_numpy()
                part["predicted"] = np.maximum(0.01, test[col].to_numpy(dtype=float))
                predictions.append(part)

    if not predictions:
        raise RuntimeError("No origins had enough leakage-safe training rows.")
    pred = pd.concat(predictions, ignore_index=True)
    pred["abs_error"] = (pred["actual"] - pred["predicted"]).abs()
    pred["smape_pct"] = (
        200 * pred["abs_error"] / (pred["actual"].abs() + pred["predicted"].abs()).clip(lower=1e-8)
    )

    pred = _add_rolling_residual_intervals(
        pred, level=args.interval_level,
        min_calibration_errors=args.min_calibration_errors,
    )

    unit_coverage = []
    for unit, group in df.groupby("unit_clean", dropna=False, sort=True):
        series = group.groupby(SERIES_KEYS)["year_month"].agg(["min", "max", "nunique"])
        span = (series["max"].map(lambda x: x.ordinal) - series["min"].map(lambda x: x.ordinal) + 1)
        observed = series["nunique"]
        unit_coverage.append({
            "unit": str(unit), "rows": int(len(group)),
            "products": int(group["commodity_key"].nunique()),
            "families": sorted(group["product_family"].unique().tolist()),
            "source_product_labels": int(group["commodity_variant_key"].nunique()),
            "series_count": int(len(series)),
            "series_with_minimum_history": int((observed >= args.min_history).sum()),
            "series_below_minimum_history": int((observed < args.min_history).sum()),
            "median_calendar_coverage": round(float((observed / span).median()), 3),
            "first_month": str(group["year_month"].min()),
            "last_month": str(group["year_month"].max()),
        })

    by_unit_horizon, by_unit_horizon_seasonal_matched = [], []
    by_family, by_product = [], []
    by_market_product, by_market_family, by_origin = [], [], []
    for (unit, h, model), group in pred.groupby(["unit_clean", "horizon", "model"], sort=True):
        matched = group[group["seasonal_available"]]
        if model != "seasonal_naive_12":
            by_unit_horizon.append({
                "unit": str(unit), "horizon_months": int(h), "model": model,
                "sample_scope": "all_eligible",
                **_metrics(group["actual"], group["predicted"]),
            })
        if not matched.empty:
            matched_metrics = {
                "unit": str(unit), "horizon_months": int(h), "model": model,
                "sample_scope": "same_rows_with_observed_12m_comparator",
                **_metrics(matched["actual"], matched["predicted"]),
            }
            by_unit_horizon_seasonal_matched.append(matched_metrics)
            if model == "seasonal_naive_12":
                by_unit_horizon.append(matched_metrics)
    for (unit, family, h, model), group in pred.groupby(
        ["unit_clean", "product_family", "horizon", "model"], sort=True
    ):
        by_family.append({
            "unit": str(unit), "family": str(family), "horizon_months": int(h),
            "model": model, **_metrics(group["actual"], group["predicted"]),
        })
    for (unit, product, variant, family, h, model), group in pred.groupby(
        ["unit_clean", "commodity_key", "commodity_variant_key", "product_family", "horizon", "model"], sort=True
    ):
        if len(group) >= args.min_product_predictions:
            by_product.append({
                "unit": str(unit), "commodity": str(product), "variant": str(variant),
                "family": str(family), "horizon_months": int(h), "model": model,
                **_metrics(group["actual"], group["predicted"]),
            })

    for (unit, province, market, family, h, model), group in pred.groupby(
        ["unit_clean", "province", "market_name", "product_family", "horizon", "model"],
        sort=True,
    ):
        if len(group) >= args.min_product_predictions:
            by_market_family.append({
                "unit": str(unit), "province": str(province), "market": str(market),
                "family": str(family), "horizon_months": int(h), "model": model,
                "origins": int(group["origin_month"].nunique()),
                **_metrics(group["actual"], group["predicted"]),
            })

    for (unit, province, market, product, variant, family, h, model), group in pred.groupby(
        ["unit_clean", "province", "market_name", "commodity_key", "commodity_variant_key", "product_family", "horizon", "model"],
        sort=True,
    ):
        if len(group) >= args.min_market_predictions:
            by_market_product.append({
                "unit": str(unit), "province": str(province), "market": str(market),
                "commodity": str(product), "variant": str(variant), "family": str(family),
                "horizon_months": int(h), "model": model,
                "origins": int(group["origin_month"].nunique()),
                **_metrics(group["actual"], group["predicted"]),
            })

    for (unit, origin, h, model), group in pred.groupby(
        ["unit_clean", "origin_month", "horizon", "model"], sort=True
    ):
        by_origin.append({
            "unit": str(unit), "origin_month": str(origin),
            "horizon_months": int(h), "model": model,
            **_metrics(group["actual"], group["predicted"]),
        })

    calibrated = pred[pred["interval_lower"].notna()].copy()
    interval_metrics = []
    if not calibrated.empty:
        for (unit, family, h, model), group in calibrated.groupby(
            ["unit_clean", "product_family", "horizon", "model"], sort=True
        ):
            covered = (
                (group["actual"] >= group["interval_lower"])
                & (group["actual"] <= group["interval_upper"])
            )
            coverage_pct = float(100 * covered.mean())
            interval_metrics.append({
                "unit": str(unit), "family": str(family),
                "horizon_months": int(h), "model": model,
                "n": int(len(group)),
                "origins": int(group["origin_month"].nunique()),
                "empirical_coverage_pct": round(coverage_pct, 3),
                "mean_interval_width_native_unit": round(
                    float((group["interval_upper"] - group["interval_lower"]).mean()), 3
                ),
                "median_calibration_sample_n": int(group["calibration_n"].median()),
                "target_coverage_pct": round(args.interval_level * 100, 1),
                "coverage_status": (
                    "under_coverage"
                    if coverage_pct < args.interval_level * 100 - args.interval_coverage_tolerance_pct
                    else "within_tolerance"
                ),
            })

    interval_unit_metrics = []
    interval_origin_metrics = []
    interval_family_origin_metrics = []
    if not calibrated.empty:
        for (unit, family, origin, h, model), group in calibrated.groupby(
            ["unit_clean", "product_family", "origin_month", "horizon", "model"], sort=True
        ):
            covered = (
                (group["actual"] >= group["interval_lower"])
                & (group["actual"] <= group["interval_upper"])
            )
            interval_family_origin_metrics.append({
                "unit": str(unit), "family": str(family), "origin_month": str(origin),
                "horizon_months": int(h), "model": model,
                "n": int(len(group)),
                "empirical_coverage_pct": round(float(100 * covered.mean()), 3),
                "mean_interval_width_native_unit": round(
                    float((group["interval_upper"] - group["interval_lower"]).mean()), 3
                ),
            })

        for (unit, origin, h, model), group in calibrated.groupby(
            ["unit_clean", "origin_month", "horizon", "model"], sort=True
        ):
            covered = (
                (group["actual"] >= group["interval_lower"])
                & (group["actual"] <= group["interval_upper"])
            )
            interval_origin_metrics.append({
                "unit": str(unit), "origin_month": str(origin),
                "horizon_months": int(h), "model": model,
                "n": int(len(group)),
                "empirical_coverage_pct": round(float(100 * covered.mean()), 3),
                "mean_interval_width_native_unit": round(
                    float((group["interval_upper"] - group["interval_lower"]).mean()), 3
                ),
            })

        for (unit, h, model), group in calibrated.groupby(
            ["unit_clean", "horizon", "model"], sort=True
        ):
            covered = (
                (group["actual"] >= group["interval_lower"])
                & (group["actual"] <= group["interval_upper"])
            )
            interval_unit_metrics.append({
                "unit": str(unit), "horizon_months": int(h), "model": model,
                "n": int(len(group)),
                "empirical_coverage_pct": round(float(100 * covered.mean()), 3),
                "mean_interval_width_native_unit": round(
                    float((group["interval_upper"] - group["interval_lower"]).mean()), 3
                ),
            })

    ma3_predictions = pred[pred["model"] == "moving_average_3"]
    expected_interval_groups = {
        (str(unit), int(h))
        for unit, h in ma3_predictions[["unit_clean", "horizon"]]
        .drop_duplicates().itertuples(index=False, name=None)
    }
    expected_interval_family_groups = {
        (str(unit), str(family), int(h))
        for unit, family, h in ma3_predictions[
            ["unit_clean", "product_family", "horizon"]
        ].drop_duplicates().itertuples(index=False, name=None)
        if len(ma3_predictions[
            (ma3_predictions["unit_clean"] == unit)
            & (ma3_predictions["product_family"] == family)
            & (ma3_predictions["horizon"] == h)
        ]) >= args.min_interval_test_predictions
    }
    interval_gate = _interval_publication_gate(
        expected_interval_groups, expected_interval_family_groups,
        interval_unit_metrics, interval_metrics, interval_origin_metrics,
        interval_family_origin_metrics,
        min_test_predictions=args.min_interval_test_predictions,
        min_calibrated_origins=args.min_interval_calibrated_origins,
        target_level=args.interval_level,
        tolerance_pct=args.interval_coverage_tolerance_pct,
    )
    missing_interval_groups = interval_gate["missing_groups"]
    missing_interval_family_groups = interval_gate["missing_family_groups"]
    insufficient_interval_family_origins = interval_gate["insufficient_family_origins"]
    interval_undercoverage = (
        interval_gate["unit_undercoverage"] or interval_gate["family_undercoverage"]
    )
    interval_origin_undercoverage = (
        interval_gate["origin_undercoverage"] or interval_gate["family_origin_undercoverage"]
    )
    intervals_publishable = interval_gate["publishable"]

    metrics_lookup = {
        (item["unit"], item["horizon_months"], item["model"]): item["smape_pct"]
        for item in by_unit_horizon
    }
    promotion_by_unit_horizon, promotion_summary = [], []
    for unit in sorted(pred["unit_clean"].dropna().unique()):
        horizons = sorted(pred.loc[pred["unit_clean"] == unit, "horizon"].unique())
        wins = 0
        relative_deltas = []
        for h in horizons:
            baseline = metrics_lookup.get((str(unit), int(h), "moving_average_3"))
            ml_scores = {
                model: metrics_lookup.get((str(unit), int(h), model))
                for model in ("ridge", "hist_gradient_boosting")
            }
            ml_scores = {name: score for name, score in ml_scores.items() if score is not None}
            if baseline is not None and ml_scores:
                best_ml_name, best_ml_score = min(ml_scores.items(), key=lambda item: item[1])
                beats_baseline = best_ml_score < baseline
                wins += int(beats_baseline)
                relative_deltas.append(100 * (best_ml_score / max(baseline, 1e-8) - 1))
            else:
                best_ml_name, best_ml_score, beats_baseline = None, None, False
            promotion_by_unit_horizon.append({
                "unit": str(unit), "horizon_months": int(h),
                "moving_average_3_smape_pct": baseline,
                "best_ml_model": best_ml_name,
                "best_ml_smape_pct": best_ml_score,
                "ml_beats_moving_average": bool(beats_baseline),
            })
        win_rate = 100 * wins / max(len(horizons), 1)
        mean_delta = float(np.mean(relative_deltas)) if relative_deltas else None
        promotion_summary.append({
            "unit": str(unit), "horizons_tested": len(horizons),
            "ml_winning_horizons": wins,
            "ml_win_rate_pct": round(win_rate, 2),
            "mean_best_ml_relative_smape_change_pct": round(mean_delta, 2) if mean_delta is not None else None,
            "promotion_decision": (
                "eligible_for_further_validation"
                if win_rate >= 80 and mean_delta is not None and mean_delta <= -5
                else "do_not_promote_ml_keep_statistical_baseline"
            ),
        })

    report = {
        "status": "completed", "read_only": True,
        "source": "public.table_public via indexed date partitions; Python transform mirrors public.v_clean_markets",
        "taxonomy_version": TAXONOMY["schema_version"],
        "grouping": {
            "series_identity": SERIES_KEYS,
            "product_family_is_evaluation_dimension": True,
            "raw_source_label_is_variant_identity_and_provenance": True,
            "product_normalization": TAXONOMY["normalization"],
            "taxonomy_file": "config/market_product_taxonomy.json",
            "identity_policy": TAXONOMY["identity_policy"],
            "variants": "qualifiers in commodity_std and commodity_source_label remain distinct even when the clean view maps them to the same canonical product",
        },
        "unit_coverage": unit_coverage,
        "units_benchmarked": sorted(pred["unit_clean"].dropna().unique().tolist()),
        "unclassified_product_keys": sorted(
            df.loc[df["product_family"] == "unclassified", "commodity_key"].unique().tolist()
        ),
        "latest_observation_month": str(max_month),
        "rows_loaded_after_filters": int(len(df)),
        "eligible_supervised_rows": int(len(samples)),
        "rolling_origins_tested": eligible_origins,
        "horizon_months": args.max_horizon,
        "minimum_history_observations": args.min_history,
        "interval_calibration": {
            "method": "rolling-origin absolute-residual quantile by unit/family/horizon/model",
            "nominal_level_pct": round(args.interval_level * 100, 1),
            "minimum_prior_calibration_errors": args.min_calibration_errors,
            "minimum_calibrated_origins_per_eligible_family_group": args.min_interval_calibrated_origins,
            "coverage_tolerance_percentage_points": args.interval_coverage_tolerance_pct,
            "publishable_for_forecast_ui": intervals_publishable,
            "uses_only_strictly_earlier_test_origins": True,
            "limitations": "Empirical time-series coverage only; non-stationarity prevents a formal exchangeability guarantee.",
        },
        "interval_metrics_by_family_unit_horizon": interval_metrics,
        "interval_metrics_by_unit_horizon": interval_unit_metrics,
        "interval_metrics_by_origin_unit_horizon": interval_origin_metrics,
        "interval_origin_undercoverage": interval_origin_undercoverage,
        "intervals_publishable": intervals_publishable,
        "missing_interval_groups": [list(x) for x in missing_interval_groups],
        "missing_interval_family_groups": [list(x) for x in missing_interval_family_groups],
        "insufficient_interval_family_origins": insufficient_interval_family_origins,
        "models": model_names + ["naive_last", "moving_average_3", "seasonal_naive_12"],
        "metrics_by_unit_horizon": by_unit_horizon,
        "metrics_by_unit_horizon_seasonal_matched": by_unit_horizon_seasonal_matched,
        "metrics_by_family_unit_horizon": by_family,
        "metrics_by_product_unit_horizon": by_product,
        "metrics_by_market_family_unit_horizon": by_market_family,
        "metrics_by_origin_unit_horizon": by_origin,
        "ml_promotion_by_unit_horizon": promotion_by_unit_horizon,
        "ml_promotion_summary": promotion_summary,
        "metrics_by_market_product_unit_horizon": by_market_product,
        "limitations": [
            "Research benchmark only; not a production model or production forecast.",
            "Only actually observed target months are scored; no missing target is imputed.",
            "Rolling-origin coverage varies by horizon and unit.",
            "Series remain separated by source, province, market, canonical standardized product and native unit.",
            "Only case/whitespace variants are normalized; semantic aliases require reviewed taxonomy entries.",
            "Family is an evaluation/model feature, not permission to merge different products.",
            "MAE/RMSE are native-unit metrics and must not be compared across units.",
            "Prediction intervals are not calibrated.",
        ],
    }
    out = Path(args.output_dir)
    out.mkdir(parents=True, exist_ok=True)
    (out / "forecast_horizon_benchmark.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    pred.to_csv(out / "forecast_horizon_predictions.csv", index=False)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--max-horizon", type=int, default=8)
    parser.add_argument("--origins", type=int, default=8)
    parser.add_argument("--min-history", type=int, default=18)
    parser.add_argument("--min-train-rows", type=int, default=100)
    parser.add_argument("--min-product-predictions", type=int, default=20)
    parser.add_argument("--min-market-predictions", type=int, default=5)
    parser.add_argument("--min-interval-test-predictions", type=int, default=20)
    parser.add_argument("--min-interval-calibrated-origins", type=int, default=3)
    parser.add_argument("--interval-coverage-tolerance-pct", type=float, default=3.0)
    parser.add_argument("--interval-level", type=float, default=0.80)
    parser.add_argument("--min-calibration-errors", type=int, default=30)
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
        "metrics_by_family_unit_horizon": report["metrics_by_family_unit_horizon"],
    }, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
