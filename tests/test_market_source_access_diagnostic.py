"""Secret-safe, admin-only market source access diagnostic tests."""
import dataclasses
from unittest.mock import Mock

import pytest
from fastapi import HTTPException

from api import server


def _settings(monkeypatch, *, service_key="service-role-test-secret", url="https://example.supabase.co"):
    monkeypatch.setattr(
        server,
        "settings",
        dataclasses.replace(
            server.settings,
            supabase_url=url,
            supabase_service_key=service_key,
        ),
    )


def test_market_source_probe_reports_connected_without_returning_rows_or_key(monkeypatch):
    _settings(monkeypatch)
    response = Mock(status_code=200, json=lambda: [{"source": "FEWS NET"}])
    captured = {}

    def fake_get(url, **kwargs):
        captured.update(url=url, **kwargs)
        return response

    monkeypatch.setattr(server.requests, "get", fake_get)

    result = server._probe_market_source_read_access()

    assert result == {
        "service_role_configured": True,
        "source_access_status": "CONNECTED",
        "provenance_columns_verified": True,
    }
    assert captured["params"]["select"] == (
        "source,market_name,commodity_std,month_date,price_value,unit_clean"
    )
    assert captured["params"]["limit"] == 1
    assert captured["headers"]["apikey"] == "service-role-test-secret"
    assert "service-role-test-secret" not in str(result)


@pytest.mark.parametrize("status_code", [401, 403])
def test_market_source_probe_reports_denied_without_exposing_response(monkeypatch, status_code):
    _settings(monkeypatch)
    monkeypatch.setattr(server.requests, "get", lambda *args, **kwargs: Mock(status_code=status_code))

    result = server._probe_market_source_read_access()

    assert result["source_access_status"] == "DENIED"
    assert result["provenance_columns_verified"] is False


def test_market_source_probe_reports_unavailable_on_schema_or_network_error(monkeypatch):
    _settings(monkeypatch)
    monkeypatch.setattr(server.requests, "get", lambda *args, **kwargs: Mock(status_code=400))
    result = server._probe_market_source_read_access()
    assert result["source_access_status"] == "UNAVAILABLE"
    assert result["provenance_columns_verified"] is False

    monkeypatch.setattr(server.requests, "get", Mock(side_effect=TimeoutError("private detail")))
    result = server._probe_market_source_read_access()
    assert result["source_access_status"] == "UNAVAILABLE"


def test_market_source_probe_does_not_call_supabase_when_service_key_missing(monkeypatch):
    _settings(monkeypatch, service_key="")
    request = Mock()
    monkeypatch.setattr(server.requests, "get", request)

    result = server._probe_market_source_read_access()

    assert result == {
        "service_role_configured": False,
        "source_access_status": "UNAVAILABLE",
        "provenance_columns_verified": False,
    }
    request.assert_not_called()


def test_market_source_diagnostic_requires_admin_read_permission(tmp_path):
    admin = server.AdminService(db_path=tmp_path / "admin.db")
    with pytest.raises(HTTPException) as exc:
        server.admin_market_source_access_endpoint(
            actor_info=("intruder", "unknown_role"),
            admin=admin,
        )
    assert exc.value.status_code == 403
