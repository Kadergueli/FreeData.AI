"""Tests Étape 4 (P3) — Marché PRO : prévisions 4 cultures + MAPE, Watchlists, Arbitrage et Export CSV."""
import pandas as pd
import pytest
from fastapi import HTTPException

from api import server
from src.market_pro import (
    MarketWatchlistStore,
    compute_campaign_investment_plan,
    compute_farm_operating_account,
)
from src.monetization import SubscriptionStore


def _sample_state():
    fc_df = pd.DataFrame([
        {
            "commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan",
            "forecast_month": "2026-11", "last_observed_price": 210.0, "forecast_t1": 225.0,
            "source": "FreeData.td / PAM-WFP",
        },
        {
            "commodity_std": "Millet", "province": "N'Djamena", "market_name": "Dembé",
            "forecast_month": "2026-11", "last_observed_price": 320.0, "forecast_t1": 340.0,
            "source": "FreeData.td / PAM-WFP",
        },
        {
            "commodity_std": "Sorghum (red)", "province": "Mandoul", "market_name": "Koumra",
            "forecast_month": "2026-11", "last_observed_price": 190.0, "forecast_t1": 200.0,
            "source": "FreeData.td / PAM-WFP",
        },
    ])
    tr = {"Millet": {"mape_pct": 8.4, "vs_naive_pct": 12.1, "verdict": "better"}}
    return {"forecast_df": fc_df, "track_record": tr}


def test_market_pro_overview_watchlists_arbitrage_and_csv(tmp_path):
    watch_store = MarketWatchlistStore(str(tmp_path / "billing.db"))
    sub_store = SubscriptionStore(str(tmp_path / "billing.db"))
    pro_owner = "user:u_mkt_pro_1234567890abcdef123456"
    other_owner = "user:u_mkt_other_1234567890abcdef1234"
    sub_store.admin_update_subscription(
        actor="admin", target_user_id=pro_owner, plan_id="premium", status="active", period_days=30,
    )
    sub_store.admin_update_subscription(
        actor="admin", target_user_id=other_owner, plan_id="premium", status="active", period_days=30,
    )
    state = _sample_state()

    # 1. Watchlist créée et évaluée (déclenchée si seuil dépassé)
    created = server.create_market_watchlist_endpoint(
        server.MarketWatchlistCreateRequest(
            crop_id="millet", threshold_xaf_kg=300.0, direction="above", province="N'Djamena",
        ),
        owner_id=pro_owner, x_premium_key=None, watch_store=watch_store, sub_store=sub_store,
    )
    overview = server.market_pro_overview_endpoint(
        crop_id=None, state=state, owner_id=pro_owner, x_premium_key=None,
        watch_store=watch_store, sub_store=sub_store,
    )
    assert overview["validated_forecasts"][0]["historical_mape_pct"] == 8.4
    assert overview["arbitrage"][0]["origin_province"] == "Salamat"
    assert overview["arbitrage"][0]["dest_province"] == "N'Djamena"
    assert overview["arbitrage"][0]["spread_xaf_kg"] == 115.0
    assert overview["watchlists"][0]["triggered"] is True

    # 2. Isolation entre utilisateurs
    with pytest.raises(HTTPException) as exc_del:
        server.delete_market_watchlist_endpoint(
            created["watch_id"], owner_id=other_owner, x_premium_key=None,
            watch_store=watch_store, sub_store=sub_store,
        )
    assert exc_del.value.status_code == 404

    # 3. Export CSV institutionnel avec provenance & MAPE
    csv_resp = server.market_pro_export_csv_endpoint(
        crop_id="millet", state=state, owner_id=pro_owner, x_premium_key=None, sub_store=sub_store,
    )
    body = csv_resp.body.decode("utf-8")
    assert "historical_mape_pct" in body
    assert "Attribution Required" in body
    assert "Millet" in body


def test_spatial_arbitrage_and_agro_credit_passport(tmp_path):
    from pathlib import Path
    from src.agro_indicators import AgroIndicatorStore

    sub_store = SubscriptionStore(str(tmp_path / "billing.db"))
    pro_owner = "user:u_mkt_agro_1234567890abcdef12345"
    sub_store.admin_update_subscription(
        actor="admin", target_user_id=pro_owner, plan_id="premium", status="active", period_days=30,
    )
    state = _sample_state()
    state["hist_df"] = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Logone Occidental", "year_month": "2024-05", "value": 180.0},
        {"commodity_std": "Millet", "province": "Logone Occidental", "year_month": "2025-05", "value": 240.0},
        {"commodity_std": "Millet", "province": "Logone Occidental", "year_month": "2026-05", "value": 260.0},
    ])
    state["passport_df"] = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Logone Occidental", "credit_score": 74.0, "risk_grade": "B", "ltv_ratio": 0.65},
    ])

    arb = server.markets_spatial_arbitrage_endpoint(
        crop_id="millet", transport_cost_xaf_kg=35.0, tonnage=10.0,
        state=state, owner_id=pro_owner, x_premium_key=None, sub_store=sub_store,
    )
    assert arb["historical_mape_pct"] == 8.4
    assert arb["routes"][0]["origin_province"] == "Salamat"
    assert arb["routes"][0]["net_margin_xaf_kg"] == 80.0
    assert arb["routes"][0]["estimated_net_margin_xaf"] == 800000.0
    assert any("PAM-WFP" in source for source in arb["sources"])

    agro_store = AgroIndicatorStore(str(tmp_path / "agro.db"))
    real_csv = Path(__file__).resolve().parent.parent / "freedatatd-agriculture-commercial-clean.csv"
    if real_csv.exists():
        agro_store.ingest_csv(str(real_csv))
    cp = server.credit_passport_agro_endpoint(
        server.AgroCreditPassportRequest(
            province="Logone Occidental", crop_id="millet", area_hectares=5.0, loan_amount_xaf=500000.0,
        ),
        state=state, owner_id=pro_owner, x_premium_key=None, agro_store=agro_store, sub_store=sub_store,
    )
    assert cp["profile"] == "agro"
    assert len(cp["scenarios"]) == 3
    assert cp["scenarios"][0]["scenario"] == "stress_floor"
    assert cp["scenarios"][0]["price_xaf_kg"] == 180.0
    assert cp["market_credit_passport"]["risk_grade"] == "B"
    if real_csv.exists():
        assert cp["cereal_yield_mean_2020_2024_kg_ha"] is not None
        assert cp["dry_years_risk"]["observed_july_aug_years"] >= 1
        assert cp["scenarios"][0]["dscr"] > 0



def test_forecast_uses_t1_never_the_fitted_value():
    """`predicted_price` est la valeur ajustée du dernier mois observé : elle ne doit jamais passer pour une prévision."""
    from src.agro_engine import _extract_crop_market_signals
    df = pd.DataFrame([{
        "commodity_std": "Millet", "province": "Lac", "market_name": "Bol", "forecast_month": "2026-12",
        "last_observed_price": 300.0, "predicted_price": 999.0, "forecast_t1": 330.0,
    }])
    sig = _extract_crop_market_signals(df, "Lac")["millet"]
    assert sig["predicted_xaf_kg"] == 330.0 and sig["change_pct"] == 10.0
    no_t1 = df.drop(columns=["forecast_t1"])
    assert _extract_crop_market_signals(no_t1, "Lac")["millet"]["predicted_xaf_kg"] is None


def test_campaign_plan_never_recommends_negative_margin_or_zero_bags():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "year_month": f"202{y}-{m:02d}", "value": 200.0}
        for y in (4, 5, 6) for m in range(1, 13)
    ])
    forecast = pd.DataFrame([{
        "commodity_std": "Millet", "province": "Salamat", "last_observed_month": "2026-10",
        "last_observed_price": 200.0, "forecast_t1": 150.0,
    }])
    loss_making = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=forecast, capital_xaf=100000.0,
        origin_province="Salamat", crop_id="millet", holding_months=1,
        bag_weight_kg=100.0, transport_per_bag_xaf=0.0,
        storage_per_bag_month_xaf=0.0, loss_pct=0.0,
    )
    assert loss_making["recommended_plan"] is None
    assert loss_making["recommendation_status"] == "no_viable_opportunity"
    assert loss_making["all_opportunities"][0]["recommendation_eligible"] is False
    assert loss_making["all_opportunities"][0]["recommendation_status"] == "negative_central_margin"

    no_bag = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=forecast, capital_xaf=1.0,
        origin_province="Salamat", crop_id="millet", holding_months=1,
    )
    assert no_bag["recommended_plan"] is None
    assert no_bag["all_opportunities"][0]["recommendation_status"] == "capital_insufficient"



def test_campaign_plan_uses_latest_forecast_period_and_latest_observation_not_row_order():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "year_month": "2026-01", "value": 300.0},
        {"commodity_std": "Millet", "province": "Salamat", "year_month": "2024-01", "value": 100.0},
    ])
    forecast = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan",
         "forecast_month": "2026-10", "last_observed_month": "2026-09",
         "last_observed_price": 220.0, "forecast_t1": 900.0},
        {"commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan",
         "forecast_month": "2026-11", "last_observed_month": "2026-10",
         "last_observed_price": 240.0, "forecast_t1": 280.0},
        {"commodity_std": "Millet", "province": "Salamat", "market_name": "Aboudeia",
         "forecast_month": "2026-11", "last_observed_month": "2026-10",
         "last_observed_price": 260.0, "forecast_t1": 320.0},
    ])
    result = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=forecast, capital_xaf=1_000_000.0,
        origin_province="Salamat", crop_id="millet", holding_months=1,
    )
    item = result["all_opportunities"][0]
    assert item["forecast_month"] == "2026-11"
    assert item["forecast_rows_used"] == 2
    assert item["last_observed_month"] == "2026-10"
    assert item["buy_price_xaf_kg"] == 250.0
    assert result["recommended_plan"]["scenarios"][1]["sell_price_xaf_kg"] == 300.0


def test_campaign_plan_uses_observation_month_and_exposes_data_scope():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "year_month": f"202{y}-{m:02d}", "value": 200.0 + m}
        for y in (4, 5, 6) for m in range(1, 13)
    ])
    forecast = pd.DataFrame([{
        "commodity_std": "Millet", "province": "Salamat", "last_observed_month": "2026-08",
        "last_observed_price": 210.0, "forecast_t1": 240.0,
    }])
    result = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=forecast, capital_xaf=1000000.0,
        origin_province="Salamat", crop_id="millet", holding_months=2,
    )
    item = result["all_opportunities"][0]
    assert item["last_observed_month"] == "2026-08"
    assert item["data_scope"] == "province"
    assert item["used_national_fallback"] is False
    assert item["history_year_count"] == 3
    assert item["history_source_provinces"] == ["Salamat"]
    assert item["forecast_source_provinces"] == ["Salamat"]
    assert item["forecast_observations"] == 1


def test_campaign_plan_flags_nonlocal_history_and_forecast_fallbacks():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Mandoul", "year_month": f"202{y}-{m:02d}", "value": 200.0}
        for y in (4, 5, 6) for m in range(1, 13)
    ])
    forecast = pd.DataFrame([{
        "commodity_std": "Millet", "province": "Mandoul", "last_observed_month": "2026-08",
        "last_observed_price": 210.0, "forecast_t1": 240.0,
    }])
    result = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=forecast, capital_xaf=1000000.0,
        origin_province="Salamat", crop_id="millet", holding_months=2,
    )
    item = result["all_opportunities"][0]
    assert item["used_nonlocal_fallback"] is True
    assert item["used_national_fallback"] is True
    assert item["history_data_scope"] == "commodity_fallback"
    assert item["forecast_data_scope"] == "commodity_fallback"
    assert item["history_source_provinces"] == ["Mandoul"]
    assert item["forecast_source_provinces"] == ["Mandoul"]


def test_campaign_plan_handles_observed_price_without_observation_month():
    forecast = pd.DataFrame([{
        "commodity_std": "Millet",
        "province": "Salamat",
        "last_observed_price": 225.0,
        "forecast_t1": 250.0,
    }])
    result = compute_campaign_investment_plan(
        hist_df=pd.DataFrame(),
        forecast_df=forecast,
        capital_xaf=500000.0,
        origin_province="Salamat",
        crop_id="millet",
        holding_months=2,
    )

    item = result["all_opportunities"][0]
    assert item["buy_price_xaf_kg"] == 225.0
    assert item["last_observed_month"] is None
    assert item["forecast_month"] is None
    assert item["forecast_source_provinces"] == ["Salamat"]
    assert item["forecast_observations"] == 1
    assert item["target_exit_month"] == ""


def test_spatial_arbitrage_requires_declared_costs_for_net_profit_and_roi():
    from src.market_pro import compute_spatial_arbitrage_detailed

    forecasts = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan",
         "forecast_month": "2026-11", "last_observed_month": "2026-10",
         "forecast_t1": 225.0, "ci_low_80": 200.0, "ci_high_80": 250.0,
         "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "N'Djamena", "market_name": "Dembé",
         "forecast_month": "2026-11", "last_observed_month": "2026-10",
         "forecast_t1": 340.0, "ci_low_80": 300.0, "ci_high_80": 380.0,
         "source": "PAM-WFP"},
    ])

    gross = compute_spatial_arbitrage_detailed(
        forecasts, {}, crop_id="millet", transport_cost_xaf_kg=None, tonnage=10.0,
    )
    route = gross["routes"][0]
    assert route["spread_xaf_kg"] == 115.0
    assert route["net_margin_xaf_kg"] is None
    assert route["estimated_net_margin_xaf"] is None
    assert route["roi_pct"] is None
    assert route["commercial_signal"] == "gross_spread_only"
    assert route["spread_low_80_xaf_kg"] == 50.0

    net = compute_spatial_arbitrage_detailed(
        forecasts, {}, crop_id="millet", transport_cost_xaf_kg=35.0, tonnage=10.0,
    )
    net_route = net["routes"][0]
    assert net_route["net_margin_xaf_kg"] == 80.0
    assert net_route["estimated_net_margin_xaf"] == 800000.0
    assert net_route["roi_pct"] is not None
    assert net_route["commercial_signal"] == "positive_after_declared_transport"
    assert net_route["costs_excluded"] == [
        "stockage", "pertes", "manutention", "taxes", "financement", "retours à vide",
    ]


def test_spatial_arbitrage_compares_only_the_latest_common_forecast_month():
    from src.market_pro import compute_spatial_arbitrage_detailed

    forecasts = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "forecast_month": "2026-10",
         "forecast_t1": 180.0, "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "Salamat", "forecast_month": "2026-11",
         "forecast_t1": 220.0, "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "N'Djamena", "forecast_month": "2026-11",
         "forecast_t1": 310.0, "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "Mandoul", "forecast_month": "2026-10",
         "forecast_t1": 500.0, "source": "PAM-WFP"},
    ])

    result = compute_spatial_arbitrage_detailed(
        forecasts, {}, crop_id="millet", transport_cost_xaf_kg=20.0, tonnage=2.0,
    )
    assert result["forecast_month"] == "2026-11"
    assert {r["origin_province"] for r in result["routes"]} == {"Salamat"}
    assert {r["dest_province"] for r in result["routes"]} == {"N'Djamena"}
    assert result["routes"][0]["spread_xaf_kg"] == 90.0

def test_spatial_arbitrage_falls_back_to_latest_month_shared_by_two_provinces():
    from src.market_pro import compute_spatial_arbitrage_detailed

    forecasts = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "forecast_month": "2026-11",
         "forecast_t1": 220.0, "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "N'Djamena", "forecast_month": "2026-11",
         "forecast_t1": 310.0, "source": "PAM-WFP"},
        {"commodity_std": "Millet", "province": "Mandoul", "forecast_month": "2026-12",
         "forecast_t1": 410.0, "source": "PAM-WFP"},
    ])

    result = compute_spatial_arbitrage_detailed(
        forecasts, {}, crop_id="millet",
    )

    assert result["status"] == "ok"
    assert result["forecast_month"] == "2026-11"
    assert len(result["routes"]) == 1
    assert result["routes"][0]["origin_province"] == "Salamat"
    assert result["routes"][0]["dest_province"] == "N'Djamena"
    assert result["routes"][0]["spread_xaf_kg"] == 90.0

def test_legacy_market_overview_arbitrage_uses_latest_shared_month():
    from src.market_pro import compute_inter_province_arbitrage

    forecasts = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "forecast_month": "2026-11",
         "forecast_t1": 220.0},
        {"commodity_std": "Millet", "province": "N'Djamena", "forecast_month": "2026-11",
         "forecast_t1": 310.0},
        {"commodity_std": "Millet", "province": "Mandoul", "forecast_month": "2026-12",
         "forecast_t1": 410.0},
    ])

    result = compute_inter_province_arbitrage(forecasts, crop_id="millet")

    assert len(result) == 1
    assert result[0]["forecast_month"] == "2026-11"
    assert result[0]["origin_province"] == "Salamat"
    assert result[0]["dest_province"] == "N'Djamena"
    assert result[0]["spread_xaf_kg"] == 90.0




def test_farm_account_flags_missing_opex_and_does_not_invent_dscr():
    hist = pd.DataFrame([
        {
            "province": "Lac",
            "commodity_std": "Millet",
            "value": 250.0,
            "year_month": "2025-10",
        }
    ])
    forecast = pd.DataFrame([
        {
            "province": "Lac",
            "commodity_std": "Millet",
            "forecast_t1": 270.0,
        }
    ])

    result = compute_farm_operating_account(
        province="Lac",
        crop_id="millet",
        area_hectares=1.0,
        hist_df=hist,
        forecast_df=forecast,
        national_agro_rows=[],
        target_yield_kg_ha=1000.0,
        seed_cost_per_ha_xaf=0.0,
        fertilizer_cost_per_ha_xaf=0.0,
        labor_cost_per_ha_xaf=0.0,
        land_prep_irrigation_per_ha_xaf=0.0,
        harvest_postharvest_per_ha_xaf=0.0,
        other_opex_per_ha_xaf=0.0,
        capex_total_xaf=200_000.0,
        loan_amount_xaf=50_000.0,
        interest_rate_pct=12.0,
    )

    notes = " ".join(result["investor_readiness_notes"])
    assert "Aucune charge OPEX" in notes
    assert "DSCR non calculé" in notes
    assert result["debt_service_xaf"] is None
    assert result["debt_service_status"] == "unavailable_missing_repayment_schedule"
    assert all(scenario["dscr"] is None for scenario in result["scenarios"])
    assert result["history_data_scope"] == "province"
    assert result["forecast_data_scope"] == "province"
    assert result["used_nonlocal_fallback"] is False
    assert result["history_source_provinces"] == ["Lac"]
    assert result["forecast_source_provinces"] == ["Lac"]


def test_farm_account_flags_nonlocal_price_fallback():
    hist = pd.DataFrame([
        {
            "province": "Mandoul",
            "commodity_std": "Millet",
            "value": 250.0,
            "year_month": "2025-10",
        }
    ])
    forecast = pd.DataFrame([
        {
            "province": "Mandoul",
            "commodity_std": "Millet",
            "forecast_t1": 270.0,
        }
    ])

    result = compute_farm_operating_account(
        province="Salamat",
        crop_id="millet",
        area_hectares=1.0,
        hist_df=hist,
        forecast_df=forecast,
        national_agro_rows=[],
        target_yield_kg_ha=1000.0,
        seed_cost_per_ha_xaf=10000.0,
        fertilizer_cost_per_ha_xaf=10000.0,
        labor_cost_per_ha_xaf=10000.0,
        land_prep_irrigation_per_ha_xaf=10000.0,
        harvest_postharvest_per_ha_xaf=10000.0,
        other_opex_per_ha_xaf=10000.0,
    )

    assert result["province"] == "Salamat"
    assert result["history_data_scope"] == "commodity_fallback"
    assert result["forecast_data_scope"] == "commodity_fallback"
    assert result["used_nonlocal_fallback"] is True
    assert result["history_source_provinces"] == ["Mandoul"]
    assert result["forecast_source_provinces"] == ["Mandoul"]
    assert result["scenarios"][0]["data_scope"] == "commodity_fallback"
    assert result["scenarios"][1]["source_provinces"] == ["Mandoul"]
    notes = " ".join(result["investor_readiness_notes"]).lower()
    assert "ne pas interpréter" in notes
    assert "salamat" in notes and "mandoul" in notes

def test_farm_account_tracks_forecast_source_when_it_caps_stress_price():
    hist = pd.DataFrame([
        {
            "province": "Salamat",
            "commodity_std": "Millet",
            "value": 300.0,
            "year_month": "2025-10",
        }
    ])
    forecast = pd.DataFrame([
        {
            "province": "Mandoul",
            "commodity_std": "Millet",
            "forecast_t1": 200.0,
        }
    ])

    result = compute_farm_operating_account(
        province="Salamat",
        crop_id="millet",
        area_hectares=1.0,
        hist_df=hist,
        forecast_df=forecast,
        national_agro_rows=[],
        target_yield_kg_ha=1000.0,
        seed_cost_per_ha_xaf=10000.0,
        fertilizer_cost_per_ha_xaf=10000.0,
        labor_cost_per_ha_xaf=10000.0,
        land_prep_irrigation_per_ha_xaf=10000.0,
        harvest_postharvest_per_ha_xaf=10000.0,
        other_opex_per_ha_xaf=10000.0,
    )

    stress, central, storage = result["scenarios"]
    assert result["history_data_scope"] == "province"
    assert result["forecast_data_scope"] == "commodity_fallback"
    assert stress["market_price_xaf_kg"] == 200.0
    assert stress["data_scope"] == "commodity_fallback"
    assert stress["source_provinces"] == ["Mandoul"]
    assert stress["source_observations"] == 1
    assert central["data_scope"] == "commodity_fallback"
    assert central["source_observations"] == 1
    assert storage["data_scope"] == "province"
    assert storage["source_observations"] == 1
    assert stress["label"] == "Scénario prudent (prix bas historique ou ML)"
    assert storage["source_provinces"] == ["Salamat"]

