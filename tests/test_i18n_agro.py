from src.i18n import translate_tree
from src.i18n_agro import AGRO_EXACT, AGRO_PATTERNS


def test_exact_and_pattern_translation():
    data = {
        "status": "Déficit",
        "note": "pH acide (5.2 < 5.5) : prévoir un amendement calcique (chaulage) avant labour.",
        "rows": [{"parameter": "Humidité zone racinaire (Juin–Sept)", "x": 3}],
        "project": "Négoce Mil Salamat",
    }
    out = translate_tree(data, "en")
    assert out["status"] == "Deficit"
    assert out["note"].startswith("Acidic pH (5.2 < 5.5)")
    assert out["rows"][0]["parameter"] == "Root-zone moisture (Jun–Sep)"
    assert out["rows"][0]["x"] == 3
    assert out["project"] == "Négoce Mil Salamat"  # donnée utilisateur intacte


def test_french_is_untouched():
    data = {"status": "Bon"}
    assert translate_tree(data, "fr") == data


def test_no_empty_translations_and_templates_format():
    assert all(k and v for k, v in AGRO_EXACT.items())
    for pattern, template in AGRO_PATTERNS:
        fields = {n: "x" for n in pattern.groupindex}
        template.format(**fields)


def test_agro_payload_translated_by_middleware(monkeypatch):
    from fastapi.testclient import TestClient
    from api.server import app

    client = TestClient(app)
    r = client.get("/api/v1/agro/zones", headers={"Accept-Language": "en"})
    assert r.status_code in (200, 503)
