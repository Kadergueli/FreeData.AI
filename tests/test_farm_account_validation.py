import math

import pandas as pd
import pytest

from src.market_pro import compute_farm_operating_account


def _compute(**overrides):
    args = {
        "province": "Salamat",
        "crop_id": "millet",
        "area_hectares": 2.0,
        "hist_df": pd.DataFrame([
            {"commodity_std": "Millet", "province": "Salamat", "year_month": "2026-10", "value": 300.0, "source": "WFP"},
        ]),
        "forecast_df": pd.DataFrame([
            {"commodity_std": "Millet", "province": "Salamat", "forecast_month": "2026-11", "forecast_t1": 320.0, "source": "model-a"},
        ]),
        "target_yield_kg_ha": 1000.0,
        "seed_cost_per_ha_xaf": 10000.0,
    }
    args.update(overrides)
    return compute_farm_operating_account(**args)


@pytest.mark.parametrize("area", [0, -1, 500001])
def test_invalid_area_is_rejected_not_silently_clamped(area):
    with pytest.raises(ValueError, match="superficie"):
        _compute(area_hectares=area)


@pytest.mark.parametrize("discount", [-1, 51])
def test_invalid_discount_is_rejected(discount):
    with pytest.raises(ValueError, match="décote"):
        _compute(farmgate_discount_pct=discount)


def test_negative_costs_are_rejected():
    with pytest.raises(ValueError, match="coûts"):
        _compute(seed_cost_per_ha_xaf=-1)


def test_non_finite_inputs_are_rejected():
    with pytest.raises(ValueError, match="finis"):
        _compute(capex_total_xaf=math.inf)
    with pytest.raises(ValueError, match="finis"):
        _compute(area_hectares=math.nan)


def test_interest_rate_and_yield_bounds():
    with pytest.raises(ValueError, match="taux"):
        _compute(interest_rate_pct=101)
    with pytest.raises(ValueError, match="rendement"):
        _compute(target_yield_kg_ha=60000)


def test_yield_source_is_always_disclosed():
    assert _compute()["yield_source_type"] == "user_input"

    proxy = _compute(
        target_yield_kg_ha=None,
        national_agro_rows=[{"indicator": "cereal_yield", "reference_date": "2022-01-01", "value": 900.0}],
    )
    assert proxy["yield_source_type"] == "world_bank_national_proxy"
    assert proxy["yield_is_proxy"] is True
    assert "non spécifique à la parcelle" in proxy["yield_source"]

    fallback = _compute(target_yield_kg_ha=None, national_agro_rows=[])
    assert fallback["yield_source_type"] == "technical_fallback"
    assert "non observée" in fallback["yield_source"]
    assert any("valeur technique de repli" in n for n in fallback["investor_readiness_notes"])


def test_malformed_national_rows_do_not_crash():
    result = _compute(
        target_yield_kg_ha=None,
        national_agro_rows=[
            {"indicator": "cereal_yield", "reference_date": "abc", "value": "x"},
            {"indicator": "cereal_yield", "reference_date": "2022-01-01", "value": -5},
        ],
    )
    assert result["yield_source_type"] == "technical_fallback"
