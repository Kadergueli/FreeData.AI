"""Regression tests for variant selection in Gold forecast inputs."""
import pandas as pd

from scripts.update_predictions import prepare_market_forecast_inputs
from src.forecasting import build_six_month_ma3_forecasts, run_forecasting_pipeline


def test_scheduled_refresh_prefers_highest_record_count_for_t1_and_keeps_variants():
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
    # Extra source records make dry the clear record-count winner.
    for month in months[:8]:
        rows.append({
            "source": "WFP",
            "province": "Salamat",
            "market_name": "Am-Timan",
            "commodity_std": "Millet",
            "commodity_source_label": "Millet (dry)",
            "year_month": month,
            "value": 300.0,
        })

    legacy_df, variant_df = prepare_market_forecast_inputs(pd.DataFrame(rows))

    assert len(legacy_df) == len(months)
    assert set(legacy_df["commodity_source_label"]) == {"Millet (dry)"}
    assert legacy_df["value"].eq(300.0).all()
    assert not legacy_df.duplicated(
        ["source", "province", "market_name", "commodity_std", "year_month"]
    ).any()
    _, t1 = run_forecasting_pipeline(legacy_df)
    assert len(t1) == 1
    assert t1.iloc[0]["value"] == 300.0

    # Six-month input retains every source record so monthly medians are not lost.
    assert len(variant_df) == len(rows)
    assert set(variant_df["commodity_source_label"]) == {"Millet (dry)", "Millet (fresh)"}
    assert variant_df.duplicated(
        ["source", "province", "market_name", "commodity_std", "commodity_source_label", "year_month"]
    ).sum() == 8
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


def test_variant_tie_break_is_deterministic():
    rows = []
    for label in ("Millet (fresh)", "Millet (dry)"):
        rows.append({
            "source": "WFP",
            "province": "Salamat",
            "market_name": "Am-Timan",
            "commodity_std": "Millet",
            "commodity_source_label": label,
            "year_month": pd.Period("2026-10", freq="M"),
            "value": 300.0,
        })
    legacy_df, _ = prepare_market_forecast_inputs(pd.DataFrame(rows))
    assert set(legacy_df["commodity_source_label"]) == {"Millet (dry)"}



def test_six_month_input_preserves_multiple_records_for_monthly_median():
    months = pd.period_range("2025-01", periods=22, freq="M")
    rows = [{
        "source": "WFP",
        "province": "Salamat",
        "market_name": "Am-Timan",
        "commodity_std": "Millet",
        "commodity_source_label": "Millet (dry)",
        "year_month": month,
        "value": 300.0,
    } for month in months]
    # Each of the latest three months has two source observations.
    for month in months[-3:]:
        rows.append({
            "source": "WFP",
            "province": "Salamat",
            "market_name": "Am-Timan",
            "commodity_std": "Millet",
            "commodity_source_label": "Millet (dry)",
            "year_month": month,
            "value": 500.0,
        })

    _, variant_df = prepare_market_forecast_inputs(pd.DataFrame(rows))

    assert len(variant_df) == len(rows)
    result = build_six_month_ma3_forecasts(
        variant_df, as_of_month="2026-10", months_ahead=6, max_horizon=8
    )
    assert len(result) == 1
    forecasts = result.iloc[0]["forecast_horizons"]
    assert len(forecasts) == 6
    # Monthly medians are 400, 400, 400; MA3 must therefore be 400.
    assert all(item["predicted_price"] == 400.0 for item in forecasts)
