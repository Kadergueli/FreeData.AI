import pandas as pd
import pytest

from scripts.update_predictions import (
    FORECAST_SRC_COLS,
    PASSPORT_COLS,
    _records,
    build_exports,
    sanitize_optional_forecast_horizons,
    validate_pipeline_outputs,
)


def _valid_frames():
    kg = pd.DataFrame({
        "year_month": [pd.Period("2026-10", freq="M")],
        "value": [100.0],
        "source": ["WFP"],
        "province": ["Salamat"],
        "market_name": ["Am Timan"],
        "commodity_std": ["Millet"],
    })
    forecast = pd.DataFrame([{
        "source": "WFP",
        "province": "Salamat",
        "market_name": "Am Timan",
        "commodity_std": "Millet",
        "last_observed_month": "2026-10",
        "value": 100.0,
        "forecast_month": "2026-11",
        "forecast_t1": 102.0,
        "ci_low_80": 90.0,
        "ci_high_80": 114.0,
        "hist_mae": 5.0,
        "predicted_price": 99.0,
        "deviation_pct": 1.0,
        "forecast_quality": "standard",
        "interval_status": "calibrated_80",
        "forecast_horizons": [],
    }], columns=FORECAST_SRC_COLS)
    passport = pd.DataFrame([{
        "province": "Salamat",
        "commodity_std": "Millet",
        "credit_score": 72.0,
        "grade": "B",
        "ltv_ratio": 0.5,
        "policy_recommendation": "standard",
        "s_stability": 70.0,
        "s_drawdown": 75.0,
        "s_logistics": 70.0,
        "s_coverage": 73.0,
        "median_price": 100.0,
        "cv_pct": 5.0,
        "max_drawdown_pct": 2.0,
        "obs_months": 12,
    }], columns=PASSPORT_COLS)
    return kg, forecast, passport


def test_validate_pipeline_outputs_accepts_valid_t_plus_one_outputs():
    kg, forecast, passport = _valid_frames()

    result = validate_pipeline_outputs(kg, forecast, passport)

    assert result["input_rows"] == 1
    assert result["forecast_rows"] == 1
    assert result["passport_rows"] == 1
    assert result["latest_input_month"] == "2026-10"


@pytest.mark.parametrize("bad_target", ["2026-10", "2026-12"])
def test_validate_pipeline_outputs_rejects_non_t_plus_one(bad_target):
    kg, forecast, passport = _valid_frames()
    forecast.loc[0, "forecast_month"] = bad_target

    with pytest.raises(ValueError, match="T\\+1"):
        validate_pipeline_outputs(kg, forecast, passport)


def test_validate_pipeline_outputs_rejects_duplicate_forecast_series():
    kg, forecast, passport = _valid_frames()
    forecast = pd.concat([forecast, forecast], ignore_index=True)

    with pytest.raises(ValueError, match="dupliquées"):
        validate_pipeline_outputs(kg, forecast, passport)


def test_validate_pipeline_outputs_rejects_invalid_credit_score():
    kg, forecast, passport = _valid_frames()
    passport.loc[0, "credit_score"] = 120

    with pytest.raises(ValueError, match="hors de"):
        validate_pipeline_outputs(kg, forecast, passport)


def test_validate_pipeline_outputs_rejects_empty_input():
    kg, forecast, passport = _valid_frames()

    with pytest.raises(ValueError, match="aucune observation"):
        validate_pipeline_outputs(kg.iloc[0:0], forecast, passport)



def _six_month_payload():
    months = pd.period_range("2027-01", periods=6, freq="M")
    return [{
        "horizon": horizon,
        "forecast_month": str(month),
        "last_observed_month": "2026-10",
        "predicted_price": 100.0,
        "method": "MA3",
        "commodity_source_label": "Millet",
        "reliability_status": "caution" if horizon <= 5 else "limited_evidence",
    } for horizon, month in zip(range(3, 9), months)]


def test_validate_pipeline_outputs_accepts_six_month_ma3_payload():
    kg, forecast, passport = _valid_frames()
    forecast.loc[0, "forecast_horizons"] = _six_month_payload()

    result = validate_pipeline_outputs(kg, forecast, passport)

    assert result["forecast_rows"] == 1


def test_validate_pipeline_outputs_rejects_inconsistent_multi_month_target():
    kg, forecast, passport = _valid_frames()
    forecast.loc[0, "forecast_horizons"] = _six_month_payload()
    forecast.loc[0, "forecast_horizons"][2]["forecast_month"] = "2027-07"

    with pytest.raises(ValueError, match="mois cible incohérent"):
        validate_pipeline_outputs(kg, forecast, passport)



def test_build_exports_and_json_records_preserve_nested_forecast_horizons():
    kg, forecast, passport = _valid_frames()
    payload = _six_month_payload()
    forecast.loc[0, "forecast_horizons"] = payload

    forecast_export, _ = build_exports(forecast, passport)
    records = _records(forecast_export)

    assert records[0]["forecast_horizons"] == payload
    assert records[0]["last_observed_price"] == 100.0
    assert "value" not in records[0]



def test_invalid_optional_horizon_is_cleared_without_rejecting_t_plus_one():
    kg, forecast, passport = _valid_frames()
    forecast.loc[0, "forecast_horizons"] = _six_month_payload()
    forecast.loc[0, "forecast_horizons"][2]["forecast_month"] = "2027-07"

    cleaned, warnings = sanitize_optional_forecast_horizons(forecast)

    assert cleaned.loc[0, "forecast_horizons"] == []
    assert len(warnings) == 1
    result = validate_pipeline_outputs(kg, cleaned, passport)
    assert result["forecast_rows"] == 1
    assert forecast.loc[0, "forecast_horizons"][0]["forecast_month"] == "2027-01"


def test_non_list_optional_horizon_is_cleared_without_rejecting_t_plus_one():
    kg, forecast, passport = _valid_frames()
    forecast.loc[0, "forecast_horizons"] = "invalid"

    cleaned, warnings = sanitize_optional_forecast_horizons(forecast)

    assert cleaned.loc[0, "forecast_horizons"] == []
    assert len(warnings) == 1
    assert validate_pipeline_outputs(kg, cleaned, passport)["forecast_rows"] == 1



def test_optional_horizon_with_wrong_source_month_is_cleared():
    _, forecast, _ = _valid_frames()
    forecast.loc[0, "forecast_horizons"] = _six_month_payload()
    forecast.loc[0, "forecast_horizons"][0]["last_observed_month"] = "2026-09"

    cleaned, warnings = sanitize_optional_forecast_horizons(forecast)

    assert cleaned.loc[0, "forecast_horizons"] == []
    assert len(warnings) == 1
