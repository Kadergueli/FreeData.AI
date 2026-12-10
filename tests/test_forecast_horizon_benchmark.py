import unittest

import numpy as np
import pandas as pd

from scripts.benchmark_forecast_horizons import (
    _add_rolling_residual_intervals,
    _transform_market_rows,
    _build_samples,
    _metrics,
    _interval_publication_gate,
    classify_family,
    normalize_product,
)


class IntervalPublicationGateTests(unittest.TestCase):
    def test_origin_undercoverage_blocks_publication(self):
        result = _interval_publication_gate(
            {("xaf/kg", 1)}, {("xaf/kg", "cereals", 1)},
            [{"unit":"xaf/kg","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","family":"cereals","horizon_months":1,"model":"moving_average_3","n":100,"origins":3,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","origin_month":"2026-04","horizon_months":1,"model":"moving_average_3","n":25,"empirical_coverage_pct":60.0}],
            [{"unit":"xaf/kg","family":"cereals","origin_month":o,"horizon_months":1,"model":"moving_average_3","n":25,"empirical_coverage_pct":82.0} for o in ("2026-02","2026-03","2026-04")],
            min_test_predictions=20,min_calibrated_origins=3,target_level=0.80,tolerance_pct=3.0,
        )
        self.assertTrue(result["origin_undercoverage"])
        self.assertFalse(result["publishable"])

    def test_small_origin_group_does_not_trigger_undercoverage(self):
        result = _interval_publication_gate(
            {("xaf/kg", 1)}, {("xaf/kg", "cereals", 1)},
            [{"unit":"xaf/kg","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","family":"cereals","horizon_months":1,"model":"moving_average_3","n":100,"origins":3,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","origin_month":"2026-04","horizon_months":1,"model":"moving_average_3","n":19,"empirical_coverage_pct":0.0}],
            [{"unit":"xaf/kg","family":"cereals","origin_month":o,"horizon_months":1,"model":"moving_average_3","n":25,"empirical_coverage_pct":82.0} for o in ("2026-02","2026-03","2026-04")],
            min_test_predictions=20,min_calibrated_origins=3,target_level=0.80,tolerance_pct=3.0,
        )
        self.assertFalse(result["origin_undercoverage"])
        self.assertTrue(result["publishable"])

    def test_family_undercoverage_blocks_publication(self):
        result = _interval_publication_gate(
            {("xaf/kg",1)}, {("xaf/kg","cereals",1)},
            [{"unit":"xaf/kg","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","family":"cereals","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":50.0}],
            [],
            [{"unit":"xaf/kg","family":"cereals","origin_month":o,"horizon_months":1,"model":"moving_average_3","n":25,"empirical_coverage_pct":82.0} for o in ("2026-02","2026-03","2026-04")],
            min_test_predictions=20,min_calibrated_origins=3,target_level=0.80,tolerance_pct=3.0,
        )
        self.assertTrue(result["family_undercoverage"])
        self.assertFalse(result["publishable"])

    def test_family_group_requires_three_calibrated_origins(self):
        result = _interval_publication_gate(
            {("xaf/kg",1)}, {("xaf/kg","cereals",1)},
            [{"unit":"xaf/kg","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","family":"cereals","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [],
            [{"unit":"xaf/kg","family":"cereals","origin_month":"2026-04","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            min_test_predictions=20,min_calibrated_origins=3,target_level=0.80,tolerance_pct=3.0,
        )
        self.assertEqual(result["insufficient_family_origins"], [["xaf/kg","cereals",1]])
        self.assertFalse(result["publishable"])


    def test_missing_unit_horizon_group_blocks_publication(self):
        result = _interval_publication_gate(
            {("xaf/kg", 1), ("xaf/kg", 2)}, {("xaf/kg", "cereals", 1)},
            [{"unit":"xaf/kg","horizon_months":1,"model":"moving_average_3","n":100,"empirical_coverage_pct":82.0}],
            [{"unit":"xaf/kg","family":"cereals","horizon_months":1,"model":"moving_average_3","n":100,"origins":3,"empirical_coverage_pct":82.0}],
            [],
            [{"unit":"xaf/kg","family":"cereals","origin_month":o,"horizon_months":1,"model":"moving_average_3","n":25,"empirical_coverage_pct":82.0} for o in ("2026-02","2026-03","2026-04")],
            min_test_predictions=20,min_calibrated_origins=3,target_level=0.80,tolerance_pct=3.0,
        )
        self.assertEqual(result["missing_groups"], [("xaf/kg", 2)])
        self.assertFalse(result["publishable"])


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

    def test_base_table_transform_matches_clean_view_rules(self):
        frame = _transform_market_rows([
            {
                "id": 1, "date_reference": "2024-01-01", "source_api": "WFP",
                "indicateur": "Millet retail price (WFP)",
                "region": "Moundou (Logone Occidental)", "valeur": 50.0,
                "unite": "XAF/500_g", "notes_publiques": None,
            },
            {
                "id": 2, "date_reference": "2024-01-31", "source_api": "FEWS NET",
                "indicateur": "Rice (5% Broken) price (retail) - N'Djamena",
                "region": "Chari-Baguirmi", "valeur": 100.0,
                "unite": "xaf/kg", "notes_publiques": "OUTLIER reviewed",
            },
            {
                "id": 3, "date_reference": "2024-02-01", "source_api": "FEWS NET",
                "indicateur": "Millet price (retail) - Abeche - Marché Central",
                "region": "Ouaddai", "valeur": 150.0,
                "unite": "xaf/kg", "notes_publiques": None,
            },
        ])
        wfp = frame.loc[frame["id"] == 1].iloc[0]
        self.assertEqual(wfp["month_date"].isoformat(), "2024-01-01")
        self.assertEqual(wfp["province"], "Logone Occidental")
        self.assertEqual(wfp["market_name"], "Moundou")
        self.assertEqual(wfp["commodity_std"], "Millet")
        self.assertEqual(wfp["unit_clean"], "xaf/kg")
        self.assertEqual(wfp["value"], 100.0)
        few = frame.loc[frame["id"] == 2].iloc[0]
        self.assertEqual(few["province"], "Chari-Baguirmi")
        self.assertEqual(few["market_name"], "N'Djamena")
        self.assertEqual(few["commodity_std"], "Rice (imported)")
        self.assertEqual(few["is_flagged_outlier"], 1)
        hyphenated = frame.loc[frame["id"] == 3].iloc[0]
        self.assertEqual(hyphenated["province"], "Ouaddai")
        self.assertEqual(hyphenated["market_name"], "Abeche - Marché Central")
        self.assertEqual(hyphenated["commodity_std"], "Millet")

    def test_lags_and_rolling_windows_use_calendar_months(self):
        months = pd.period_range("2024-01", periods=20, freq="M")
        rows = []
        for i, month in enumerate(months):
            if i == 17:  # deliberate missing calendar month
                continue
            rows.append({
                "source": "WFP", "province": "Province A", "market_name": "Market A",
                "commodity_key": "millet", "commodity_variant_key": "millet", "unit_clean": "xaf/kg",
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

    def test_metrics_ignore_missing_optional_predictions(self):
        metrics = _metrics(
            pd.Series([100.0, 110.0, 120.0]),
            pd.Series([90.0, np.nan, 130.0]),
        )
        self.assertEqual(metrics["n"], 2)
        self.assertAlmostEqual(metrics["mae_native_unit"], 10.0)
        self.assertTrue(np.isfinite(metrics["smape_pct"]))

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

    def test_source_label_variants_remain_separate_series(self):
        rows = []
        months = pd.period_range("2024-01", periods=19, freq="M")
        for variant, offset in (("rice (5% broken)", 0.0), ("rice (imported)", 10.0)):
            for i, month in enumerate(months):
                rows.append({
                    "source": "WFP", "province": "Province A", "market_name": "Market A",
                    "commodity_key": "rice (imported)", "commodity_variant_key": variant,
                    "unit_clean": "xaf/kg", "year_month": month,
                    "value": float(100 + i + offset),
                })
        samples = _build_samples(pd.DataFrame(rows), max_horizon=1, min_history=18)
        self.assertEqual(len(samples), 2)
        self.assertEqual(set(samples["product_family"]), {"cereals_and_flours"})
        self.assertEqual(
            set(samples["commodity_variant_key"]),
            {"rice (5% broken)", "rice (imported)"},
        )

    def test_different_native_units_are_different_series(self):
        rows = []
        for unit in ("xaf/kg", "xaf/l"):
            for i, month in enumerate(pd.period_range("2024-01", periods=19, freq="M")):
                rows.append({
                    "source": "WFP", "province": "Province A", "market_name": "Market A",
                    "commodity_key": "oil", "commodity_variant_key": "oil", "unit_clean": unit,
                    "year_month": month, "value": float(100 + i),
                })
        samples = _build_samples(pd.DataFrame(rows), max_horizon=1, min_history=18)
        self.assertEqual(set(samples["unit_clean"]), {"xaf/kg", "xaf/l"})


    def test_seasonal_naive_requires_a_real_observation_twelve_months_earlier(self):
        months = pd.period_range("2024-01", periods=20, freq="M")
        rows = []
        for i, month in enumerate(months):
            if i == 7:  # target month is 12 months after this missing month
                continue
            rows.append({
                "source": "WFP", "province": "Province A", "market_name": "Market A",
                "commodity_key": "millet", "commodity_variant_key": "millet",
                "unit_clean": "xaf/kg", "year_month": month,
                "value": float(100 + i),
            })
        samples = _build_samples(pd.DataFrame(rows), max_horizon=1, min_history=18)
        self.assertEqual(len(samples), 1)
        row = samples.iloc[0]
        self.assertTrue(np.isnan(row["baseline_seasonal"]))
        self.assertEqual(row["baseline_last"], 118.0)


if __name__ == "__main__":
    unittest.main()
