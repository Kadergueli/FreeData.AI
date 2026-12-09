import unittest

import pandas as pd

from scripts.benchmark_forecast_t1_logratio import _paired_t1_sensitivity


class PairedOutlierSensitivityTests(unittest.TestCase):
    def _fixture(self):
        rows = []
        values = [
            ("WFP", "Market A", "Millet", "2026-02", 100.0, 100.0, 102.0),
            ("FEWS NET", "Market B", "Maize", "2026-02", 200.0, 198.0, 200.0),
            ("WFP", "Market C", "Millet", "2026-03", 150.0, 149.0, 151.0),
            ("WFP", "Market A", "Maize", "2026-03", 110.0, 109.0, 112.0),
        ]
        for source, market, product, origin, actual, without, with_flags in values:
            row = {
                "source": source,
                "province": "Province",
                "market_name": market,
                "commodity_std": product,
                "origin_month": origin,
                "actual": actual,
            }
            for prefix in ("deployed_t1", "moving_average_3", "naive_last"):
                row[f"{prefix}_without_outliers"] = without
                row[f"{prefix}_with_outliers"] = with_flags
            rows.append(row)
        return pd.DataFrame(rows)

    def test_returns_paired_model_and_group_diagnostics(self):
        summary, predictions = _paired_t1_sensitivity(
            self._fixture(), bootstrap_replicates=100, seed=7
        )

        self.assertEqual(len(summary["models"]), 3)
        self.assertEqual(len(predictions), 12)
        deployed = next(
            item for item in summary["models"]
            if item["model"] == "deployed_hybrid_t1"
        )
        self.assertEqual(deployed["n"], 4)
        self.assertEqual(deployed["series_clusters"], 4)
        self.assertEqual(deployed["origins"], 2)
        self.assertEqual(deployed["delta_mae_with_minus_without_xaf_kg"], 0.25)
        self.assertEqual(deployed["bootstrap_replicates"], 100)
        self.assertEqual(
            deployed["bootstrap_unit"],
            "source + province + market + standardized product",
        )

        source_groups = {
            item["group"] for item in summary["groups"]
            if item["group_by"] == "source"
            and item["model"] == "deployed_hybrid_t1"
        }
        self.assertEqual(source_groups, {"WFP", "FEWS NET"})
        self.assertIn(
            "Positive delta means including OUTLIER rows increases error.",
            summary["interpretation"],
        )


    def test_two_way_bootstrap_keeps_market_products_and_contiguous_origins(self):
        from scripts.benchmark_forecast_t1_logratio import _two_way_block_bootstrap

        frame = self._fixture()
        frame["delta_abs_error_with_minus_without"] = [0.0, 2.0, 1.0, 3.0]
        frame["delta_smape_with_minus_without"] = [0.0, 1.0, 0.5, 1.5]
        result = _two_way_block_bootstrap(
            frame,
            bootstrap_replicates=40,
            seed=11,
            block_lengths=(2,),
        )
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0]["block_length_origins"], 2)
        self.assertEqual(result[0]["bootstrap_replicates"], 40)
        self.assertEqual(result[0]["market_clusters"], 3)
        self.assertEqual(
            result[0]["market_cluster_keys"],
            ["source", "province", "market_name"],
        )
        self.assertEqual(
            result[0]["resampling_axes"],
            [
                "source + province + market cluster (all products retained together)",
                "non-circular moving contiguous origin-month blocks",
            ],
        )
        self.assertEqual(len(result[0]["delta_mae_with_minus_without_xaf_kg_ci95"]), 2)
        self.assertEqual(len(result[0]["delta_smape_with_minus_without_pct_points_ci95"]), 2)

    def test_invalid_paired_predictions_are_excluded(self):
        frame = self._fixture()
        frame.loc[0, "deployed_t1_with_outliers"] = float("nan")
        summary, predictions = _paired_t1_sensitivity(
            frame, bootstrap_replicates=50, seed=9
        )
        deployed = next(
            item for item in summary["models"]
            if item["model"] == "deployed_hybrid_t1"
        )
        self.assertEqual(deployed["n"], 3)
        self.assertEqual(
            len(predictions[predictions["model"] == "deployed_hybrid_t1"]),
            3,
        )


if __name__ == "__main__":
    unittest.main()
