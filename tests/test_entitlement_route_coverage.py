"""Route-level entitlement regression tests for advanced analytics and async reports."""

import pytest
from fastapi import HTTPException

from api import server
from src.monetization import SubscriptionStore


class _AnalyticsStub:
    def get_anomalies(self, *args, **kwargs):
        return {"count": 0, "items": []}


class _JobsStub:
    def submit(self, owner_id, task):
        result = task(lambda _progress: None)
        return {"job_id": "job-test", "owner_id": owner_id, "result": result}


def _activate(store, owner_id, plan_id):
    store.admin_update_subscription(
        actor="test-admin",
        target_user_id=owner_id,
        plan_id=plan_id,
        status="active",
        period_days=30,
        reason="entitlement route test",
    )


def test_analytics_anomalies_endpoint_requires_advanced_analytics(tmp_path):
    store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    free_uid = "u" + "f" * 32
    trial_uid = "u" + "t" * 32
    premium_uid = "u" + "p" * 32
    _activate(store, f"user:{trial_uid}", "trial")
    _activate(store, f"user:{premium_uid}", "premium")

    common = {
        "province": None,
        "commodity": None,
        "limit": 50,
        "offset": 0,
        "state": {"anomalies": None},
        "svc": _AnalyticsStub(),
        "x_premium_key": None,
        "authorization": None,
        "sub_store": store,
    }

    with pytest.raises(HTTPException) as free_error:
        server.analytics_anomalies_endpoint(x_user_id=free_uid, **common)
    assert free_error.value.status_code == 403

    with pytest.raises(HTTPException) as trial_error:
        server.analytics_anomalies_endpoint(x_user_id=trial_uid, **common)
    assert trial_error.value.status_code == 403

    result = server.analytics_anomalies_endpoint(x_user_id=premium_uid, **common)
    assert result == {"count": 0, "items": []}


def test_async_report_jobs_require_premium_async_entitlement(tmp_path, monkeypatch):
    store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    monkeypatch.setattr(
        server,
        "_build_study_dossier_or_404",
        lambda payload, state: {"validation": {"can_deliver_pdf": True}},
    )
    monkeypatch.setattr(server, "render_market_study_pdf", lambda dossier, **_kw: b"%PDF-test")
    trial_owner = "user:trial_async"
    premium_owner = "user:premium_async"
    _activate(store, trial_owner, "trial")
    _activate(store, premium_owner, "premium")
    payload = server.ReportJobCreateRequest(
        commodity="Millet",
        origin_province="Salamat",
        capital_xaf=500_000,
    )
    common = {
        "payload": payload,
        "state": {},
        "x_premium_key": None,
        "store": None,
        "jobs": _JobsStub(),
        "sub_store": store,
    }

    with pytest.raises(HTTPException) as free_error:
        server.create_report_job_endpoint(owner_id="user:free_async", **common)
    assert free_error.value.status_code == 403

    with pytest.raises(HTTPException) as trial_error:
        server.create_report_job_endpoint(owner_id=trial_owner, **common)
    assert trial_error.value.status_code == 403

    result = server.create_report_job_endpoint(owner_id=premium_owner, **common)
    assert result["job_id"] == "job-test"
    assert result["result"]["pdf_bytes"] == b"%PDF-test"
    assert store.get_usage_summary(premium_owner)["quotas"]["monthly_pdf"]["used"] == 1

def test_async_report_render_failure_does_not_consume_pdf_quota(tmp_path, monkeypatch):
    store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner_id = "user:premium_render_failure"
    _activate(store, owner_id, "premium")
    monkeypatch.setattr(
        server,
        "_build_study_dossier_or_404",
        lambda payload, state: {"validation": {"can_deliver_pdf": True}},
    )

    def fail_render(_dossier, **_kw):
        raise RuntimeError("PDF renderer unavailable")

    monkeypatch.setattr(server, "render_market_study_pdf", fail_render)
    payload = server.ReportJobCreateRequest(
        commodity="Millet",
        origin_province="Salamat",
        capital_xaf=500_000,
    )

    with pytest.raises(RuntimeError, match="PDF renderer unavailable"):
        server.create_report_job_endpoint(
            payload=payload,
            state={},
            owner_id=owner_id,
            x_premium_key=None,
            store=None,
            jobs=_JobsStub(),
            sub_store=store,
        )

    assert store.get_usage_summary(owner_id)["quotas"]["monthly_pdf"]["used"] == 0

