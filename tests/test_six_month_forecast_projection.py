import numpy as np
import pandas as pd

from src.forecasting import build_six_month_ma3_forecasts


def _history(values, *, label="Millet"):
    months = pd.period_range("2024-11", periods=len(values), freq="M")
    return pd.DataFrame({
        "source": "WFP",
        "province": "Salamat",
        "market_name": "Am-Timan",
        "commodity_std": "Millet",
        "commodity_source_label": label,
        "year_month": months,
        "value": values,
    })


def test_six_month_projection_starts_after_current_month_and_uses_latest_ma3():
    values = [300.0] * 21 + [400.0, 500.0, 600.0]
    result = build_six_month_ma3_forecasts(
        _history(values), as_of_month="2026-12", months_ahead=6
    )

    assert len(result) == 1
    forecasts = result.iloc[0]["forecast_horizons"]
    assert [item["forecast_month"] for item in forecasts] == [
        "2027-01", "2027-02", "2027-03", "2027-04", "2027-05", "2027-06"
    ]
    assert [item["horizon"] for item in forecasts] == [3, 4, 5, 6, 7, 8]
    assert all(item["predicted_price"] == 500.0 for item in forecasts)
    assert all(item["method"] == "MA3" for item in forecasts)
    assert [item["reliability_status"] for item in forecasts] == [
        "caution", "caution", "caution", "limited_evidence",
        "limited_evidence", "limited_evidence",
    ]
    assert all("ci_low" not in item and "ci_high" not in item for item in forecasts)


def test_short_history_is_not_published_as_six_month_forecast():
    result = build_six_month_ma3_forecasts(
        _history([300.0] * 17), as_of_month="2026-12"
    )
    assert result.empty


def test_source_product_variants_are_not_averaged_together():
    a = _history([100.0] * 24, label="Millet (Pearl)")
    b = _history([900.0] * 24, label="Millet (local)")
    combined = pd.concat([a, b], ignore_index=True)

    result = build_six_month_ma3_forecasts(
        combined, as_of_month="2026-12"
    )
    assert len(result) == 1
    forecasts = result.iloc[0]["forecast_horizons"]
    prices_by_variant = {
        item["commodity_source_label"]: item["predicted_price"]
        for item in forecasts if item["horizon"] == 3
    }
    assert prices_by_variant == {
        "Millet (Pearl)": 100.0,
        "Millet (local)": 900.0,
    }


def test_insufficient_recent_calendar_coverage_is_not_published():
    df = _history([300.0] * 24)
    df = df[df["year_month"] != pd.Period("2026-09", freq="M")]
    df = df[df["year_month"] != pd.Period("2026-08", freq="M")]
    result = build_six_month_ma3_forecasts(
        df, as_of_month="2026-12"
    )
    assert result.empty


def test_forecast_is_deterministic_for_same_source_snapshot():
    df = _history(np.linspace(200.0, 500.0, 24).tolist())
    first = build_six_month_ma3_forecasts(df, as_of_month="2026-12")
    second = build_six_month_ma3_forecasts(df, as_of_month="2026-12")
    assert first.to_dict(orient="records") == second.to_dict(orient="records")


def test_stale_source_snapshot_is_not_projected_beyond_validated_horizon():
    # Last observation September 2026 means January-June 2027 would be H4-H9.
    # H9 is outside the benchmark, so the complete six-month path is withheld.
    df = _history([300.0] * 23)
    result = build_six_month_ma3_forecasts(
        df, as_of_month="2026-12", months_ahead=6, max_horizon=8
    )
    assert result.empty
