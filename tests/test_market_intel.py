"""Intelligence marché : fiche produit, comparateur, pouls, panier, contexte mondial, brief, alertes, accès PRO."""
import numpy as np
import pandas as pd
import pytest
from fastapi import HTTPException

from api import server
from src import market_intel as mi
from src.monetization import SubscriptionStore

MARKETS = [("Salamat", "Am Timan"), ("N'Djamena", "Dembé"), ("Mandoul", "Koumra"),
           ("Logone", "Moundou"), ("Ouaddaï", "Abéché"), ("Kanem", "Mao")]


def _history(commodities=("Millet", "Sorghum (red)", "Maize (white)", "Rice (local)"), months=60, dup=True):
    rows = []
    periods = pd.period_range("2024-01", periods=months, freq="M")
    for ci, comm in enumerate(commodities):
        for mi_, (prov, mkt) in enumerate(MARKETS):
            for k, p in enumerate(periods):
                seasonal = 1 + 0.15 * np.cos(2 * np.pi * (p.month - 9) / 12)  # cher en septembre
                val = (200 + 20 * ci + 10 * mi_) * seasonal * (1 + 0.004 * k)
                for src in (["WFP", "FEWS NET"] if dup else ["WFP"]):
                    rows.append({"source": src, "province": prov, "market_name": mkt, "commodity_std": comm,
                                 "year_month": p, "value": val, "is_flagged_outlier": 0})
    return pd.DataFrame(rows)


def test_brief_dedupes_sources_and_reports_limits():
    brief = mi.product_brief(_history(), "millet")
    assert brief["status"] == "ok" and brief["n_markets"] == 6
    assert brief["as_of"] == "2028-12"
    # Le doublon WFP/FEWS NET ne doit pas changer la médiane
    single = mi.product_brief(_history(dup=False), "millet")
    assert brief["national_median_xaf_kg"] == single["national_median_xaf_kg"]
    assert "seasonality" not in brief  # l'étude saisonnière existante fait foi (pas de second calcul)
    assert any("détail" in lim for lim in brief["limits"])
    assert "conseil d'investissement" in brief["disclaimer"]


def test_insufficient_and_unknown_product():
    assert mi.product_brief(_history()[:0], "millet")["status"] == "insufficient_data"
    assert mi.product_brief(_history(), "sesame")["status"] == "insufficient_data"
    with pytest.raises(ValueError):
        mi.product_brief(_history(), "diamant")


def test_missing_month_does_not_create_fake_variation():
    df = _history(months=14, dup=False)
    last = df["year_month"].max()
    df = df[df["year_month"] != last - 1]  # trou à M-1 : la variation mensuelle doit devenir indisponible
    brief = mi.product_brief(df, "millet")
    assert brief["mom_pct"] is None


def test_basket_weights_and_validation():
    df = _history()
    b = mi.commodity_basket(df, {"millet": 2, "sorghum": 1})
    assert b["status"] == "ok" and b["yoy_pct"] is not None
    assert sum(c["weight"] for c in b["components"]) == pytest.approx(1.0, abs=0.01)
    with pytest.raises(ValueError):
        mi.commodity_basket(df, {"millet": 1})
    with pytest.raises(ValueError):
        mi.commodity_basket(df, {"millet": -1, "sorghum": 1})
    # produit absent des données : exclu, pas d'erreur
    out = mi.commodity_basket(df, {"millet": 1, "sorghum": 1, "sugar": 1})
    assert "sugar" in out["excluded"]


def _world():
    months = pd.period_range("2025-01", periods=22, freq="M")
    rows = []
    for ind, unit, base in [("World price, maize", "US$/mt", 200.0), ("World price, urea (fertiliser)", "US$/mt", 400.0)]:
        for i, m in enumerate(months):
            rows.append({"month": m, "indicator": ind, "value": base + i, "unit": unit})
    return pd.DataFrame(rows)


def test_world_context_unavailable_and_available():
    assert mi.world_context(pd.DataFrame(), _history(), "maize")["status"] == "unavailable"
    ctx = mi.world_context(_world(), _history(), "maize")
    assert ctx["status"] == "ok" and ctx["product"]["world"]["yoy_pct"] is not None
    assert "urea" in ctx["inputs"] and "pas de lien fiable" in ctx["note"]
    assert mi.world_context(_world(), _history(), "millet")["product"]["status"] == "no_benchmark"


def _study(reliable=True):
    return {"status": "ok", "scope_province": None,
            "calendar": {"buy_months": [1, 2], "sell_months": [9], "amplitude_pct": 31.0, "reliable": reliable,
                         "min_years_observed": 3 if reliable else 2},
            "storage_strategy": {"status": "ok", "n_cycles": 12, "n_years": 3, "hit_rate_pct": 75.0,
                                 "median_return_pct": 18.0, "typical_gap_months": 7},
            "caveats": ["Moyennes historiques."]}


def test_entry_brief_reuses_existing_study_and_arbitrage():
    out = mi.entry_brief(_history(), "millet", province="Salamat", world=_world(), study=_study(),
                         arbitrage=[{"from": "A", "to": "B"}] * 5)
    assert out["status"] == "ok"
    for key in ("snapshot", "volatility", "where", "when", "arbitrage", "risks",
                "questions_before_committing", "limits", "world"):
        assert key in out
    assert "storage_window" not in out
    assert out["when"]["buy_months"] == ["janvier", "février"] and out["when"]["backtest"]["hit_rate_pct"] == 75.0
    assert "Prévisions > Saisonnalité" in out["when"]["details"]
    assert len(out["arbitrage"]) == 3
    assert all(m["province"] == "Salamat" for m in out["where"]["cheapest"])
    assert len(out["questions_before_committing"]) >= 4
    # étude absente ou non fiable : dit les choses, ne recalcule rien
    assert mi.entry_brief(_history(), "millet")["when"]["status"] == "unavailable"
    weak = mi.entry_brief(_history(), "millet", study=_study(reliable=False))
    assert any("moins de 3 années" in r for r in weak["risks"])


def test_endpoints_gate_pro_and_keep_brief_public(tmp_path):
    sub_store = SubscriptionStore(str(tmp_path / "b.db"))
    pro = "user:u_intel_pro_1234567890abcdef1234"
    free = "user:u_intel_free_1234567890abcdef123"
    sub_store.admin_update_subscription(actor="admin", target_user_id=pro, plan_id="premium", status="active", period_days=30)
    df = _history()
    assert server.market_intel_product_endpoint("millet", history=df)["status"] == "ok"
    with pytest.raises(HTTPException) as e:
        server.market_intel_product_endpoint("diamant", history=df)
    assert e.value.status_code == 422
    with pytest.raises(HTTPException) as e:
        server.market_intel_product_endpoint("millet", history=pd.DataFrame())
    assert e.value.status_code == 503
    state = {"forecast_df": pd.DataFrame(), "studies": None}
    brief = server.market_intel_entry_brief_endpoint(
        "millet", province=None, state=state, history=df, world=pd.DataFrame(), owner_id=pro,
        x_premium_key=None, sub_store=sub_store)
    assert brief["world"]["status"] == "unavailable" and brief["when"]["status"] == "unavailable"
    with pytest.raises(HTTPException) as e:
        server.market_intel_entry_brief_endpoint(
            "millet", province=None, state=state, history=df, world=pd.DataFrame(), owner_id=free,
            x_premium_key=None, sub_store=sub_store)
    assert e.value.status_code in (401, 402, 403, 503)
    # les doublons retirés ne doivent plus être exposés
    paths = {r.path for r in server.app.routes}
    for gone in ("/api/v1/market-intel/pulse", "/api/v1/market-intel/compare/{product_id}"):
        assert gone not in paths
    # les alertes sont conservées : le centre d'alertes unifié les utilise
    assert "/api/v1/market-intel/alerts" in paths and "/api/v1/market-intel/alerts/{rule_id}/ack" in paths


def test_analytics_trends_filled_from_panel_when_state_has_no_history():
    """Production : l'état ne garde qu'une ligne par série et pas de colonne date -> tendance vide avant correctif."""
    from src import market_data as md
    from src.analytics.service import AnalyticsService

    md.clear_cache()
    md._cache["price_history"] = (9e12, _history())
    try:
        state = {"hist_df": pd.DataFrame({"commodity_std": ["Millet"], "province": ["Salamat"], "value": [200.0],
                                          "year_month": [pd.Period("2026-10")]})}
        out = server.analytics_trends_endpoint(commodity="Millet", province=None, limit=24, offset=0,
                                               state=state, svc=AnalyticsService())
    finally:
        md.clear_cache()
    assert out["total"] > 12 and out["change_12m_pct"] is not None


def test_rest_history_reads_preaggregated_panel_in_one_request(monkeypatch):
    from src import market_data as md

    panel = [
        {"commodity": "millet", "province": "N'Djamena", "market_name": "Dembé",
         "months": [f"2025-{m:02d}-01" for m in range(1, 13)], "prices": [200.0 + m for m in range(12)]},
        {"commodity": "sugar", "province": "Logone", "market_name": "Moundou",
         "months": ["2025-01-01", "2025-02-01"], "prices": [700.0, None]},
    ]
    urls = []

    class _Resp:
        status_code = 200

        def raise_for_status(self):
            pass

        def json(self):
            return panel

    def fake_get(url, headers=None, params=None, timeout=None):
        urls.append(url)
        return _Resp()

    monkeypatch.setattr(md.requests, "get", fake_get)
    df = md._load_history_rest()
    assert len(urls) == 1 and urls[0].endswith("/mv_market_panel")  # jamais les relevés bruts ni la vue lourde
    assert len(df) == 13  # la valeur None est ignorée
    assert set(df["commodity_std"]) == {"millet", "sugar"}
    assert df["year_month"].iloc[0] == pd.Period("2025-01", freq="M")
    # le panneau alimente directement les analyses
    assert mi.product_brief(df, "millet")["status"] == "insufficient_data"  # 1 marché < MIN_MARKETS : honnête


def test_missing_panel_gives_actionable_reason(monkeypatch):
    from src import market_data as md

    class _Resp:
        status_code = 404

    monkeypatch.setattr(md.requests, "get", lambda *a, **k: _Resp())
    md.clear_cache()
    assert md._cached("price_history", md._load_history_rest).empty
    assert "sql/18" in md.history_status()["error"]
    md.clear_cache()


def test_cache_runs_one_load_for_concurrent_requests():
    import threading
    import time as _time

    from src import market_data as md

    md.clear_cache()
    calls = []

    def slow_loader():
        calls.append(1)
        _time.sleep(0.2)
        return pd.DataFrame({"a": [1]})

    results = []
    threads = [threading.Thread(target=lambda: results.append(md._cached("k_single", slow_loader))) for _ in range(6)]
    for th in threads:
        th.start()
    for th in threads:
        th.join()
    md.clear_cache()
    assert len(calls) == 1 and len(results) == 6 and all(len(r) == 1 for r in results)


def test_status_reports_loading_error_without_secrets():
    import requests
    from src import market_data as md

    md.clear_cache()

    class _R:
        status_code = 401

    def failing():
        raise requests.exceptions.HTTPError("401 for url https://x.supabase.co/rest?apikey=SECRET", response=_R())

    assert md._cached("price_history", failing).empty
    st = md.history_status()
    assert st["state"] == "error" and "SUPABASE_SERVICE_ROLE_KEY" in st["error"]
    assert "SECRET" not in str(st) and "supabase.co" not in str(st)
    with pytest.raises(HTTPException) as e:
        server._intel_history_or_503(pd.DataFrame())
    assert e.value.status_code == 503 and "401" in e.value.detail and "SECRET" not in e.value.detail
    md.clear_cache()


def test_maize_fews_indicators_are_exposed_as_separate_products():
    rows = []
    for product, value in [("Maize (Corn)", 310.0), ("Maize Grain (White)", 470.0)]:
        for prov, market in MARKETS:
            rows.append({
                "source": "FEWS NET", "province": prov, "market_name": market,
                "commodity_std": product, "year_month": pd.Period("2025-01", freq="M"),
                "value": value, "is_flagged_outlier": 0,
            })
    df = pd.DataFrame(rows)

    corn = mi.product_brief(df, "maize_corn")
    grain = mi.product_brief(df, "maize_grain_white")

    assert corn["status"] == "ok" and grain["status"] == "ok"
    assert corn["national_median_xaf_kg"] == 310.0
    assert grain["national_median_xaf_kg"] == 470.0
    assert corn["product_id"] != grain["product_id"]
    assert mi.PRODUCTS["maize_corn"]["world"] is None
    assert mi.PRODUCTS["maize_grain_white"]["world"] is None


def test_market_intel_prefers_source_with_more_records_for_same_market_month():
    rows = []
    for value in [200.0, 202.0, 204.0]:
        rows.append({
            "source": "WFP", "province": "Salamat", "market_name": "Am Timan",
            "commodity_std": "Millet", "year_month": pd.Period("2025-01", freq="M"),
            "value": value,
        })
    rows.append({
        "source": "FEWS NET", "province": "Salamat", "market_name": "Am Timan",
        "commodity_std": "Millet", "year_month": pd.Period("2025-01", freq="M"),
        "value": 500.0,
    })

    frame = mi._product_frame(pd.DataFrame(rows), "millet")

    assert len(frame) == 1
    assert frame.iloc[0]["value"] == pytest.approx(202.0)


def test_market_intel_keeps_both_sources_when_record_counts_tie():
    rows = []
    for source, value in [("WFP", 200.0), ("FEWS NET", 300.0)]:
        rows.append({
            "source": source, "province": "Salamat", "market_name": "Am Timan",
            "commodity_std": "Millet", "year_month": pd.Period("2025-01", freq="M"),
            "value": value,
        })

    frame = mi._product_frame(pd.DataFrame(rows), "millet")

    assert len(frame) == 1
    assert frame.iloc[0]["value"] == pytest.approx(250.0)


def test_market_spread_uses_one_reference_month_only():
    df = _history(commodities=("Millet",), dup=False)
    last = df["year_month"].max()
    # Mao n'a plus de relevé au dernier mois : il ne doit pas être complété par le mois précédent.
    df = df[~((df["market_name"] == "Mao") & (df["year_month"] == last))]
    out = mi.market_spread(df, "millet")
    assert out["status"] == "ok"
    assert out["reference_month"] == str(last)
    assert {r["month"] for r in out["markets"]} == {str(last)}
    assert "Mao" not in {r["market"] for r in out["markets"]}
    assert out["n_markets"] == 5 and out["n_excluded_no_reference_month"] == 1
    assert "source détaillée non conservée" in out["data_basis"]


def test_market_spread_complete_panel_keeps_all_markets():
    out = mi.market_spread(_history(commodities=("Millet",), dup=False), "millet")
    assert out["n_markets"] == 6 and out["n_excluded_no_reference_month"] == 0


def test_entry_brief_exposes_reference_month_and_market_count():
    out = mi.entry_brief(_history(commodities=("Millet",), dup=False), "millet")
    where = out["where"]
    assert where["reference_month"] == out["as_of"] and where["n_markets_compared"] == 6
    assert "même mois" in where["spread"]["note"]
