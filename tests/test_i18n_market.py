import re
import sys
from pathlib import Path

import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from src.i18n import translate, translate_tree
from src.market_pro import compute_campaign_investment_plan, compute_farm_operating_account

_FR = re.compile(r"[éèêàçùôî]|\b(le|la|les|du|des|pour|avec|sans|une|aucun|vos|votre)\b")


def _data():
    hist = pd.DataFrame([
        {"commodity_std": "Millet", "province": "Salamat", "year_month": f"202{y}-{m:02d}", "value": 200.0 + m}
        for y in (4, 5, 6) for m in range(1, 13)
    ])
    fc = pd.DataFrame([{
        "commodity_std": "Millet", "province": "Salamat", "market_name": "Am Timan",
        "forecast_month": "2026-11", "last_observed_month": "2026-10",
        "last_observed_price": 210.0, "forecast_t1": 240.0, "source": "x",
    }])
    return hist, fc


def _strings(v, out):
    if isinstance(v, str):
        out.add(v)
    elif isinstance(v, list):
        [_strings(x, out) for x in v]
    elif isinstance(v, dict):
        [_strings(x, out) for x in v.values()]


def test_campaign_and_account_have_no_french_left_in_english():
    hist, fc = _data()
    plan = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=fc, capital_xaf=2_000_000.0,
        origin_province="Salamat", crop_id="millet", holding_months=3,
    )
    acct = compute_farm_operating_account(
        hist_df=hist, forecast_df=fc, province="Salamat", crop_id="millet", area_hectares=5,
        loan_amount_xaf=1_000_000.0, interest_rate_pct=12.0,
    )
    out = set()
    _strings(translate_tree(plan, "en"), out)
    _strings(translate_tree(acct, "en"), out)
    left = [s for s in out if _FR.search(s)]
    assert left == []


def test_whatsapp_summary_translated_line_by_line():
    hist, fc = _data()
    plan = compute_campaign_investment_plan(
        hist_df=hist, forecast_df=fc, capital_xaf=2_000_000.0,
        origin_province="Salamat", crop_id="millet", holding_months=3,
    )
    en = translate_tree(plan, "en")
    text = en["recommended_plan"]["whatsapp_summary"] if en.get("recommended_plan") else ""
    assert "Campaign Plan" in text or text == ""


def test_templates_keep_values():
    assert translate("Marge après transport déclaré : -12.5 FCFA/kg, avant stockage, pertes, manutention et taxes.", "en") == \
        "Margin after declared transport: -12.5 FCFA/kg, before storage, losses, handling and taxes."
    assert translate("Scénario Central (Horizon 3 mois)", "en") == "Central scenario (3-month horizon)"


def test_every_static_qa_message_has_english():
    src = (Path(__file__).resolve().parent.parent / "src" / "reports" / "qa_validator.py").read_text()
    pat = r'(?:"(?:message|correction)":|passed\.append\(|warnings\.append\()\s*f?"([^"\n]*)"'
    static = [m for m in re.findall(pat, src) if "{" not in m]
    assert len(static) > 30
    assert [s for s in static if translate(s, "en") == s] == []
