"""Regression tests for the scheduled Gold refresh input grain."""
import pandas as pd

from scripts.update_predictions import prepare_market_forecast_inputs
from src.forecasting import build_six_month_ma3_forecasts, run_forecasting_pipeline


def test_scheduled_refresh_keeps_legacy_t1_grain_and_six_month_variants():
    months = pd.period_range("2025-01", periods=22, freq="M")
    rows = []
    for label, value in (("Millet (dry)", 300.0), ("Millet (fresh)", 420.0)):
        for month in months:
            rows.append({
                "source": "WFP",
                "province": "Salamat",
                "market_name": "Am-Timan",
                "commodity_std": "Millet",
                "commodity_source_label": label,
                "year_month": month,
                "value": value,
            })
    raw = pd.DataFrame(rows)

    legacy_df, variant_df = prepare_market_forecast_inputs(raw)

    assert len(legacy_df) == len(months)
    assert not legacy_df.duplicated(
        ["source", "province", "market_name", "commodity_std", "year_month"]
    ).any()
    _, t1 = run_forecasting_pipeline(legacy_df)
    assert len(t1) == 1

    assert len(variant_df) == 2 * len(months)
    horizon = build_six_month_ma3_forecasts(
        variant_df, months_ahead=6, max_horizon=8, min_history=18, as_of_month="2026-10"
    )
    assert len(horizon) == 1
    items = horizon.iloc[0]["forecast_horizons"]
    assert len(items) == 12
    assert {item["commodity_source_label"] for item in items} == {
        "Millet (dry)", "Millet (fresh)"
    }
    assert all(item["horizon"] in range(1, 7) for item in items)
