import re
from pathlib import Path

from fastapi.testclient import TestClient

from api import server
from src.i18n import EN_EXACT, pick_language, translate


def test_pick_language():
    assert pick_language(None) == "fr"
    assert pick_language("en-US,en;q=0.9") == "en"
    assert pick_language("fr-FR,fr;q=0.9,en;q=0.5") == "fr"
    assert pick_language("de-DE") == "fr"
    assert pick_language(object()) == "fr"


def test_translate_exact_pattern_and_fallback():
    assert translate("Alerte introuvable.", "en") == "Alert not found."
    assert translate("Alerte introuvable.", "fr") == "Alerte introuvable."
    assert translate("Diagnostic introuvable : abc", "en") == "Assessment not found: abc"
    assert translate("Message inconnu.", "en") == "Message inconnu."


def test_every_static_server_detail_has_an_english_translation():
    src = Path(server.__file__).read_text(encoding="utf-8")
    details = set(re.findall(r'detail="((?:[^"\\]|\\.)*)"', src))
    static = {d for d in details if "{" not in d and not d.endswith(" ")}
    missing = sorted(d for d in static if d not in EN_EXACT)
    assert not missing, f"Messages sans traduction anglaise : {missing}"


def test_error_detail_is_translated_by_accept_language():
    client = TestClient(server.app)
    fr = client.get("/api/v1/auth/me")
    en = client.get("/api/v1/auth/me", headers={"Accept-Language": "en"})
    assert fr.status_code == en.status_code >= 400
    assert fr.json()["detail"] != en.json()["detail"]
    assert "required" in en.json()["detail"].lower() or "invalid" in en.json()["detail"].lower()
