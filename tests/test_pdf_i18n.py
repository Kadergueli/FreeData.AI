"""PDF bilingues : une seule langue par document, valeurs inchangées, pas de restes de français en EN."""
import re
import sys
from dataclasses import replace
from io import BytesIO
from pathlib import Path

import pandas as pd
from pypdf import PdfReader

sys.path.insert(0, str(Path(__file__).resolve().parent))

from api import server  # noqa: E402
from src.agro_assessments import AgronomistProfileStore  # noqa: E402
from src.monetization import SubscriptionStore  # noqa: E402
from src.reports import build_market_study_dossier, render_market_study_pdf  # noqa: E402
from test_agro_pro import _seed_agro  # noqa: E402

FRENCH_RESIDUE = re.compile(
    r"\b(Etude|Resultat|Tresorerie|Previsions|Scenarios|verifiee|Reference|Sommaire|Point mort|"
    r"Chiffre d'affaires|Statut donn|Strat[ée]gie Commerciale|Observ[ée]s? \(XAF)\b"
)


def _text(pdf: bytes) -> str:
    return " ".join(" ".join((p.extract_text() or "") for p in PdfReader(BytesIO(pdf)).pages).split())


def _dossier():
    rows = []
    for prov, mk, price, fc in [("Lac", "Bol", 210.0, 220.0), ("N'Djamena", "Dembe", 340.0, 330.0)]:
        rows.append({"source": "WFP", "province": prov, "market_name": mk, "commodity_std": "Millet",
                     "last_observed_month": "2026-10", "last_observed_price": price, "forecast_month": "2026-11",
                     "forecast_t1": fc, "ci_low_80": fc - 25, "ci_high_80": fc + 25, "hist_mae": 18.0})
    cp = pd.DataFrame([{"province": "Lac", "commodity_std": "Millet", "credit_score": 82.0, "grade": "A",
                        "ltv_ratio": 0.8, "cv_pct": 8.5, "max_drawdown_pct": 6.0}])
    st = server.build_state_from_gold(pd.DataFrame(rows), cp)
    st["agent"].provider.retrieve_rag_chunks = lambda q, match_count=3: []
    return build_market_study_dossier(st["agent"].provider, commodity="Millet", origin_province="Lac",
                                      dest_province="N'Djamena", capital_xaf=1_000_000)


def test_market_study_pdf_french_has_accents_and_english_is_translated():
    dossier = _dossier()
    fr = _text(render_market_study_pdf(dossier))
    assert "Étude de Préfaisabilité" in fr
    assert "Trésorerie cumulée" in fr
    en = _text(render_market_study_pdf(dossier, lang="en"))
    assert "Pre-feasibility Study" in en
    assert "Cumulative cash" in en
    assert "1 000 000 XAF" in en  # valeurs inchangées
    assert not FRENCH_RESIDUE.search(en), FRENCH_RESIDUE.search(en)


def test_agro_pdf_english(tmp_path):
    ind_store, assess_store = _seed_agro(tmp_path)
    profile_store = AgronomistProfileStore(str(tmp_path / "agro.db"))
    sub_store = SubscriptionStore(str(tmp_path / "billing.db"))
    proj_store = server.ProjectStore(str(tmp_path / "projects.db"))
    owner = "user:u_pro_agro_1234567890abcdef1234567"
    sub_store.admin_update_subscription(actor="admin", target_user_id=owner, plan_id="premium", status="active", period_days=30)
    profile_store.submit_profile(owner, firm_name="Dr. Moussa — Bureau Agro", license_number="AGR-TD-001",
                                 address="N'Djamena", contact="+235 66 00 00 00")
    profile_store.review_profile(owner, status="approved", reviewed_by="admin")
    res = server.create_agro_field_assessment_endpoint(
        server.AgroFieldAssessmentRequest(province_hub="Moundou", gps_lat=8.65, gps_lon=16.25, area_hectares=5.0),
        owner_id=owner, x_premium_key=None, store=ind_store, assess_store=assess_store,
        project_store=proj_store, sub_store=sub_store,
    )
    aid = res["assessment"]["id"]
    kw = dict(owner_id=owner, x_premium_key=None, assess_store=assess_store, profile_store=profile_store, sub_store=sub_store)
    fr_resp = server.agro_field_assessment_pdf_endpoint(aid, payload=server.AgroFieldPdfRequest(), **kw)
    en_resp = server.agro_field_assessment_pdf_endpoint(aid, payload=server.AgroFieldPdfRequest(), accept_language="en", **kw)
    fr, en = _text(fr_resp.body), _text(en_resp.body)
    assert "BULLETIN D'ANALYSE" in fr and "AGRONOMIC & SOIL ANALYSIS REPORT" in en
    assert "Dr. Moussa — Bureau Agro" in en  # données saisies intactes
    assert "Parcelle" not in en and "Matrice Comparative" not in en
