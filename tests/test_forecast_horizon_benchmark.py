import unittest

import numpy as np
import pandas as pd

from scripts.benchmark_forecast_horizons import (
    _add_rolling_residual_intervals,
    _build_samples,
    _metrics,
    classify_family,
    normalize_product,
)


class ForecastGroupingTests(unittest.TestCase):
    def test_normalization_does_not_merge_semantic_variants(self):
        self.assertEqual(normalize_product("  Wheat   Flour "), "wheat flour")
        self.assertEqual(normalize_product(None), "")
        self.assertNotEqual(normalize_product("Millet"), normalize_product("Millet (Pearl)"))
        self.assertNotEqual(normalize_product("Rice (local)"), normalize_product("Rice (imported)"))

    def test_family_classification_is_separate_from_product_identity(self):
        self.assertEqual(classify_family("millet (pearl)"), "cereals_and_flours")
        self.assertEqual(classify_family("fish (dry)"), "fish")
        self.assertEqual(classify_family("groundnut oil"), "oils_and_energy")
        self.assertEqual(classify_family("unmapped commodity xyz"), "unclassified")

    def test_lags_and_rolling_windows_use_calendar_months(self):
        months = pd.period_range("2024-01", periods=20, freq="M")
        rows = []
        for i, month in enumerate(months):
            if i == 17:  # deliberate missing calendar month
                continue
            rows.append({
                "source": "WFP", "province": "Province A", "market_name": "Market A",
                "commodity_key": "millet", "unit_clean": "xaf/kg",
                "year_month": month, "value": float(100 + i),
            })
        samples = _build_samples(pd.DataFrame(rows), max_horizon=1, min_history=18)
        self.assertEqual(len(samples), 1)
        row = samples.iloc[0]
        self.assertEqual(row["price_at_origin"], 118.0)
        self.assertTrue(np.isnan(row["lag_1"]))  # prior calendar month is missing
        self.assertEqual(row["lag_2"], 116.0)
        self.assertEqual(row["mean_3"], 117.0)  # observed values in last 3 calendar months
        self.assertAlmostEqual(row["coverage_3"], 2 / 3)

    def test_error_metrics_include_distribution_and_native_units(self):
        metrics = _metrics(pd.Series([100.0, 100.0, 100.0]), pd.Series([90.0, 100.0, 80.0]))
        self.assertEqual(metrics["n"], 3)
        self.assertIn("mae_native_unit", metrics)
        self.assertIn("smape_median_pct", metrics)
        self.assertIn("smape_p90_pct", metrics)
        self.assertIn("wape_pct", metrics)
        self.assertNotIn("mae_xaf_kg", metrics)

    def test_intervals_use_only_earlier_origins(self):
        rows = []
        for origin in ("2026-01", "2026-02", "2026-03"):
            for _ in range(35):
                rows.append({
                    "unit_clean": "xaf/kg", "product_family": "cereals_and_flours",
                    "horizon": 1, "model": "naive_last", "origin_month": origin,
                    "actual": 100.0, "predicted": 90.0, "abs_error": 10.0,
                })
        result = _add_rolling_residual_intervals(
            pd.DataFrame(rows), level=0.80, min_calibration_errors=30
        )
        january = result[result["origin_month"] == "2026-01"]
        february = result[result["origin_month"] == "2026-02"]
        march = result[result["origin_month"] == "2026-03"]
        self.assertTrue(january["interval_lower"].isna().all())
        self.assertTrue((february["calibration_n"] == 35).all())
        self.assertTrue((march["calibration_n"] == 70).all())
        self.assertTrue((february["interval_lower"] == 80.0).all())
        self.assertTrue((february["interval_upper"] == 100.0).all())

    def test_different_native_units_are_different_series(self):
        rows = []
        for unit in ("xaf/kg", "xaf/l"):
            for i, month in enumerate(pd.period_range("2024-01", periods=19, freq="M")):
                rows.append({
                    "source": "WFP", "province": "Province A", "market_name": "Market A",
                    "commodity_key": "oil", "unit_clean": unit,
                    "year_month": month, "value": float(100 + i),
                })
        samples = _build_samples(pd.DataFrame(rows), max_horizon=1, min_history=18)
        self.assertEqual(set(samples["unit_clean"]), {"xaf/kg", "xaf/l"})


if __name__ == "__main__":
    unittest.main()
