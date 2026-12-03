"""Regression tests for the market panel refresh after Gold publication."""

from types import SimpleNamespace

from api import server
from scripts import update_predictions


def test_market_panel_refresh_uses_service_role_rpc(monkeypatch):
    calls = []
    monkeypatch.setattr(
        update_predictions,
        "settings",
        SimpleNamespace(supabase_url="https://example.supabase.co", supabase_service_key="service-key"),
    )

    class Response:
        def raise_for_status(self):
            return None

    def fake_post(url, headers=None, json=None, timeout=None):
        calls.append((url, headers, json, timeout))
        return Response()

    monkeypatch.setattr(update_predictions.requests, "post", fake_post)
    update_predictions._refresh_market_panel()

    assert calls[0][0] == "https://example.supabase.co/rest/v1/rpc/refresh_market_panel"
    assert calls[0][1]["apikey"] == "service-key"
    assert calls[0][2] == {}


def test_api_refresh_invalidates_market_cache_before_reloading(monkeypatch):
    calls = []
    monkeypatch.setattr(server, "_require_admin_token", lambda *args, **kwargs: None)
    monkeypatch.setattr(server.market_data_provider, "clear_cache", lambda: calls.append("cache"))
    monkeypatch.setattr(server, "refresh_engines", lambda: calls.append("engines"))

    result = server.manual_refresh(x_admin_token="test-admin-token")

    assert calls == ["cache", "engines"]
    assert result["market_cache"] == "cleared"


def test_api_refresh_helper_skips_when_credentials_missing(monkeypatch, capsys):
    monkeypatch.setattr(update_predictions, "settings", SimpleNamespace(admin_token=""))
    monkeypatch.delenv("API_BASE_URL", raising=False)

    update_predictions._refresh_api_if_configured()

    assert "API refresh ignoré" in capsys.readouterr().out
