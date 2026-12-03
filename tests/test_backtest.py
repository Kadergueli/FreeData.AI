"""Tests for fair rolling-origin comparisons across all forecast baselines."""
import pandas as pd

from src.backtest import summarize


def test_summarize_uses_one_common_sample_including_seasonal_naive():
    rows = []
    methods = ("naive", "seasonal_naive", "ma3", "seasonal_drift", "model")
    origins = ("2025-01", "2025-02")
    errors = {
        "naive": 10.0,
        "seasonal_naive": 8.0,
        "ma3": 7.0,
        "seasonal_drift": 9.0,
        "model": 6.0,
    }
    for origin in origins:
        for method in methods:
            # The seasonal baseline has no matching observation for the second origin.
            if method == "seasonal_naive" and origin == "2025-02":
                continue
            error = errors[method]
            rows.append({
                "source": "WFP",
                "province": "Salamat",
                "market_name": "Am-Timan",
                "commodity_std": "Millet",
                "origin": origin,
                "method": method,
                "forecast": 100.0 + error,
                "actual": 100.0,
                "last": 100.0,
                "abs_err": error,
                "pct_err": error,
                "direction_ok": False,
                "in_ci": method == "model",
                "ci_low": 90.0,
                "ci_high": 110.0,
            })
    result = summarize(pd.DataFrame(rows))
    counts = result["methods"].set_index("method")["n"].to_dict()

    assert set(counts) == set(methods)
    assert set(counts.values()) == {1}
    assert result["n_points"] == 1
    assert "seasonal_naive" in result["tests"]
    # Same common sample: MA3 error is 7 and model error is 6,
    # so MAE(MA3) - MAE(model) must be positive (model wins).
    paired = result["tests"]["model_vs_ma3"]
    assert paired is not None
    assert paired[0] == 1.0
    assert paired[1] > 0
