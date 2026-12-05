"""Dossier de décision PDF : verdict cohérent avec l'app, FR/EN, accès PRO, quota."""
import re
import sys
from io import BytesIO
from pathlib import Path

import pandas as pd
import pytest
from fastapi import HTTPException
from pypdf import PdfReader

sys.path.insert(0, str(Path(__file__).resolve().parent))

from api import server  # noqa: E402
from src.monetization import SubscriptionStore  # noqa: E402
from src.reports.decision_pdf import campaign_verdict, farm_verdict, fmt_xaf, fx_note, render_decision_dossier_pdf  # noqa: E402


def _state():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "year_month": "2026-10", "value": 200.0, "source": "WFP"},
        {"commodity_std": "Millet", "province": "Salamat", "year_month": "2026-09", "value": 190.0, "source": "WFP"},
    ])
    fc = pd.DataFrame([{"commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan", "forecast_month": "2026-11",
                        "last_observed_month": "2026-10", "last_observed_price": 200.0, "forecast_t1": 260.0, "source": "m"}])
    return {"hist_df": hist, "forecast_df": fc, "track_record": None, "agro_national_rows": []}


def _text(pdf: bytes) -> str:
    return " ".join(" ".join((p.extract_text() or "") for p in PdfReader(BytesIO(pdf)).pages).split())


def _pro(tmp_path):
    store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner = "user:u" + "p" * 32
    store.admin_update_subscription(actor="admin", target_user_id=owner, plan_id="premium", status="active", period_days=30)
    return store, owner


def test_fx_note_uses_fixed_peg_and_usd_only_when_configured(monkeypatch):
    monkeypatch.delenv("USD_XAF_RATE", raising=False)
    note = fx_note(655_957, "en")
    assert "1,000 EUR" in note and "655.957" in note and "USD" not in note
    monkeypatch.setenv("USD_XAF_RATE", "600")
    monkeypatch.setenv("USD_XAF_RATE_DATE", "2026-12-01")
    assert "USD" in fx_note(600_000, "fr") and "2026-12-01" in fx_note(600_000, "fr")
    assert fmt_xaf(-12345, "fr") == "−12 345 FCFA" and fmt_xaf(12345, "en") == "12,345 XAF"


def test_verdict_levels_match_app_logic():
    solid = {"breakeven_price_xaf_kg": 100, "scenarios": [
        {"sell_price_xaf_kg": 120, "net_profit_xaf": 10}, {"sell_price_xaf_kg": 150, "net_profit_xaf": 50}]}
    fragile = {"breakeven_price_xaf_kg": 140, "scenarios": [
        {"sell_price_xaf_kg": 120, "net_profit_xaf": -10}, {"sell_price_xaf_kg": 150, "net_profit_xaf": 50}]}
    negative = {"breakeven_price_xaf_kg": 140, "scenarios": [
        {"sell_price_xaf_kg": 120, "net_profit_xaf": -10}, {"sell_price_xaf_kg": 130, "net_profit_xaf": -5}]}
    assert campaign_verdict(solid, "fr")["level"] == "solid"
    assert campaign_verdict(fragile, "en")["level"] == "fragile"
    assert campaign_verdict(negative, "en")["title"] == "Not profitable with these assumptions"
    assert farm_verdict({"opex_total_xaf": 0}, "fr")["level"] == "incomplete"


def test_endpoint_requires_pro_and_returns_bilingual_pdf(tmp_path):
    store, owner = _pro(tmp_path)
    free = "user:u" + "f" * 32
    body = server.DecisionDossierRequest(kind="campaign", campaign=server.CampaignPlanRequest(
        capital_xaf=1_000_000, origin_province="Salamat", crop_id="millet", holding_months=2))
    common = dict(state=_state(), x_premium_key=None, sub_store=store)
    with pytest.raises(HTTPException) as err:
        server.markets_decision_dossier_pdf_endpoint(body, owner_id=free, **common)
    assert err.value.status_code == 403
    fr = _text(server.markets_decision_dossier_pdf_endpoint(body, owner_id=owner, **common).body)
    en = _text(server.markets_decision_dossier_pdf_endpoint(body, owner_id=owner, accept_language="en", **common).body)
    assert "Dossier de décision" in fr and "Hypothèses saisies" in fr and re.search(r"Page \d sur \d", fr)
    assert "Decision dossier" in en and "Entered assumptions" in en and re.search(r"Page \d of \d", en)
    assert "EUR" in en and "Hypothèses" not in en


def test_farm_dossier_and_missing_params(tmp_path):
    store, owner = _pro(tmp_path)
    farm = server.DecisionDossierRequest(kind="farm", farm=server.FarmOperatingAccountRequest(
        province="Salamat", crop_id="millet", area_hectares=2.0, target_yield_kg_ha=1000.0, seed_cost_per_ha_xaf=10000.0))
    resp = server.markets_decision_dossier_pdf_endpoint(farm, state=_state(), owner_id=owner, x_premium_key=None, sub_store=store, accept_language="en")
    assert resp.body.startswith(b"%PDF-")
    with pytest.raises(HTTPException) as err:
        server.markets_decision_dossier_pdf_endpoint(server.DecisionDossierRequest(kind="farm"), state=_state(), owner_id=owner,
                                                     x_premium_key=None, sub_store=store)
    assert err.value.status_code == 422


def test_pdf_renders_without_scenarios_verdict():
    pdf = render_decision_dossier_pdf(kind="farm", inputs={}, result={"opex_total_xaf": 0, "scenarios": []}, lang="en")
    assert "Costs to complete" in _text(pdf)
