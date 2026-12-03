"""Regression tests for P0 audit fixes: /admin/me, owner_id unification, read-only /billing/me, PRO project studies & 404."""
from dataclasses import replace

import pytest
from fastapi import HTTPException

from api import server
from src.monetization import SubscriptionStore
from src.projects.store import ProjectStore


def test_admin_me_endpoint_returns_actor_role_and_permissions():
    res = server.admin_me_endpoint(actor_info=("analyst1", "read_only_analyst"))
    assert res["actor"] == "analyst1"
    assert res["role"] == "read_only_analyst"
    assert res["permissions"] == ["read_overview"]

    res_super = server.admin_me_endpoint(actor_info=("root_admin", "super_admin"))
    assert "manage_users" in res_super["permissions"]
    assert "manage_system" in res_super["permissions"]


def test_owner_id_isolates_pro_users_and_syncs_billing_quotas(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "settings", replace(server.settings, premium_api_keys="pro-key-1234567890"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))

    uid_a = "u" + "a" * 32
    uid_b = "u" + "b" * 32
    owner_a = server._require_project_owner(x_user_id=uid_a, x_premium_key="pro-key-1234567890", authorization=None)
    owner_b = server._require_project_owner(x_user_id=uid_b, x_premium_key="pro-key-1234567890", authorization=None)
    assert owner_a == f"user:{uid_a}"
    assert owner_b == f"user:{uid_b}"
    assert owner_a != owner_b

    # Simulate chat & PDF consumption via unified helper, then verify /billing/me shows exact counts
    server._consume_user_quota(owner_a, "pro-key-1234567890", "daily_chat", sub_store, "limit")
    server._consume_user_quota(owner_a, "pro-key-1234567890", "monthly_pdf", sub_store, "limit")

    summary_a = server.get_my_billing_endpoint(owner_id=owner_a, x_premium_key="pro-key-1234567890", sub_store=sub_store)
    assert summary_a["subscription"]["effective_plan_id"] == "premium"
    assert summary_a["quotas"]["daily_chat"]["used"] == 1
    assert summary_a["quotas"]["daily_chat"]["limit"] == 500
    assert summary_a["quotas"]["monthly_pdf"]["used"] == 1
    assert summary_a["quotas"]["monthly_pdf"]["limit"] == 50

    # User B remains completely isolated at 0
    summary_b = server.get_my_billing_endpoint(owner_id=owner_b, x_premium_key="pro-key-1234567890", sub_store=sub_store)
    assert summary_b["quotas"]["daily_chat"]["used"] == 0


def test_billing_me_is_read_only_and_respects_admin_cancellation(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "settings", replace(server.settings, premium_api_keys="pro-key-1234567890"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))

    out = server.get_my_billing_endpoint(
        owner_id="user:active_free",
        x_premium_key="pro-key-1234567890",
        sub_store=sub_store,
    )
    assert out["subscription"]["effective_plan_id"] == "premium"
    assert out["quotas"]["daily_chat"]["limit"] == 500
    assert sub_store.get_subscription("user:active_free")["plan_id"] == "free"

    sub_store.admin_update_subscription(
        actor="admin",
        target_user_id="user:cancelled",
        plan_id="premium",
        status="cancelled",
        reason="Revoked by admin",
    )
    out_revoked = server.get_my_billing_endpoint(
        owner_id="user:cancelled",
        x_premium_key="pro-key-1234567890",
        sub_store=sub_store,
    )
    assert out_revoked["subscription"]["status"] == "cancelled"
    assert out_revoked["subscription"]["effective_plan_id"] == "free"


def test_project_study_requires_premium_key_and_404_on_unknown_study_id(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "settings", replace(server.settings, premium_api_keys="pro-key-1234567890"))
    store = ProjectStore(db_path=str(tmp_path / "proj.db"), artifacts_dir=str(tmp_path / "art"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    proj = store.create_project("user:bob", name="Mon Projet")

    monkeypatch.setattr(
        server,
        "_build_study_dossier_or_404",
        lambda req, st: {"commodity": "Millet", "commodity_fr": "Mil", "origin_province": "Lac", "validation": {"can_deliver_pdf": True}},
    )
    monkeypatch.setattr(server, "render_market_study_pdf", lambda d: b"%PDF-1.4 mock")

    req = server.ProjectStudyCreateRequest(
        commodity="Millet",
        origin_province="Lac",
        capital_xaf=500000,
        study_id="FD-DOES-NOT-EXIST",
    )
    # Without X-Premium-Key -> 403
    with pytest.raises(HTTPException) as exc_403:
        server.create_project_study_version_endpoint(
            proj["project_id"],
            req,
            state={},
            owner_id="user:bob",
            x_premium_key=None,
            store=store,
            sub_store=sub_store,
        )
    assert exc_403.value.status_code == 403

    # With valid X-Premium-Key and unknown study_id -> 404
    with pytest.raises(HTTPException) as exc_404:
        server.create_project_study_version_endpoint(
            proj["project_id"],
            req,
            state={},
            owner_id="user:bob",
            x_premium_key="pro-key-1234567890",
            store=store,
            sub_store=sub_store,
        )
    assert exc_404.value.status_code == 404


def test_admin_suspension_blocks_jwt_and_login_and_lists_email(tmp_path, monkeypatch):
    from src.admin import AdminService
    from src.auth import AuthStore

    monkeypatch.setenv("AUTH_SECRET", "super-secret-auth-key-for-tests-123456")
    auth_store = AuthStore(db_path=str(tmp_path / "auth.db"))
    admin_svc = AdminService(db_path=str(tmp_path / "admin.db"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    monkeypatch.setattr(server, "_AUTH_STORE", auth_store)
    monkeypatch.setattr(server, "_ADMIN_SERVICE", admin_svc)

    reg = server.auth_register_endpoint(
        server.AuthRegisterRequest(email="suspended@freedata.td", password="StrongPassword123!", display_name="Kader"),
        auth_store=auth_store,
    )
    uid = reg["user"]["user_id"]
    owner_id = f"user:{uid}"
    bearer = f"Bearer {reg['token']}"

    # Admin user list shows email and supports both q and search
    listed = server.admin_list_users_endpoint(
        q=None,
        search="suspended@freedata.td",
        status=None,
        limit=50,
        offset=0,
        actor_info=("root", "super_admin"),
        admin=admin_svc,
        sub_store=sub_store,
        auth_store=auth_store,
    )
    assert len(listed["users"]) == 1
    assert listed["users"][0]["email"] == "suspended@freedata.td"
    assert listed["users"][0]["status"] == "active"

    # Admin suspends the user
    server.admin_set_user_status_endpoint(
        owner_id,
        server.AdminUserStatusRequest(status="suspended", reason="Test suspension"),
        actor_info=("root", "super_admin"),
        admin=admin_svc,
        auth_store=auth_store,
    )

    # Active JWT is immediately blocked with 403
    with pytest.raises(HTTPException) as exc_jwt:
        server._require_project_owner(x_user_id=None, x_premium_key=None, authorization=bearer)
    assert exc_jwt.value.status_code == 403

    # Re-login is also blocked
    with pytest.raises(HTTPException) as exc_login:
        server.auth_login_endpoint(
            server.AuthLoginRequest(email="suspended@freedata.td", password="StrongPassword123!"),
            auth_store=auth_store,
        )
    assert exc_login.value.status_code == 401


def test_max_projects_limit_and_privacy_deletion_purges_conversations(tmp_path):
    from src.conversations import ConversationStore

    store = ProjectStore(db_path=str(tmp_path / "proj.db"), artifacts_dir=str(tmp_path / "art"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    conv_store = ConversationStore(db_path=str(tmp_path / "conv.db"))
    owner_id = "user:" + "u" + "c" * 32

    # Free plan allows up to 5 active projects
    for i in range(5):
        server.create_project_endpoint(
            server.ProjectCreateRequest(name=f"Projet {i+1}"),
            owner_id=owner_id,
            x_premium_key=None,
            store=store,
            sub_store=sub_store,
        )

    # 6th active project -> 429
    with pytest.raises(HTTPException) as exc_limit:
        server.create_project_endpoint(
            server.ProjectCreateRequest(name="Projet 6"),
            owner_id=owner_id,
            x_premium_key=None,
            store=store,
            sub_store=sub_store,
        )
    assert exc_limit.value.status_code == 429

    # Privacy deletion purges both projects and cloud conversations
    conv_store.upsert_conversation(
        owner_id,
        {"id": "conv-1", "title": "Test", "messages": [{"role": "user", "text": "Bonjour"}]},
    )
    assert len(conv_store.list_conversations(owner_id)) == 1
    out = server.delete_my_data_endpoint(confirm=True, owner_id=owner_id, store=store, conv_store=conv_store)
    assert out["deleted_projects"] == 5
    assert out["deleted_conversations"] == 1
    assert len(conv_store.list_conversations(owner_id)) == 0



def test_chat_quota_uses_persistent_counter_as_single_source(tmp_path, monkeypatch):
    from src.entitlements import EntitlementManager

    monkeypatch.setattr(server, "settings", replace(server.settings, premium_api_keys="pro-key-1234567890"))
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner_id = "user:" + "u" + "d" * 32
    guest_entitlements = EntitlementManager()

    first = server._consume_user_quota(
        owner_id, None, "daily_chat", sub_store, "chat limit"
    )
    second = server._consume_user_quota(
        owner_id, None, "daily_chat", sub_store, "chat limit"
    )

    assert first is not None
    assert second is not None
    assert first["used"] == 1
    assert second["used"] == 2
    assert second["remaining"] == 28
    # Authenticated requests are accounted for only in SubscriptionStore.
    assert guest_entitlements.get_entitlements("free", owner_id)["used_today"] == 0
    billing = server.get_my_billing_endpoint(
        owner_id=owner_id, x_premium_key=None, sub_store=sub_store
    )
    assert billing["quotas"]["daily_chat"]["used"] == 2


def test_domains_endpoint_reads_authenticated_quota_from_subscription_store(tmp_path, monkeypatch):
    from src.entitlements import EntitlementManager

    owner_id = "user:" + "u" + "e" * 32
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    ent = EntitlementManager()
    monkeypatch.setattr(server, "_resolve_owner_id_optional", lambda **kwargs: owner_id)

    server._consume_user_quota(owner_id, None, "daily_chat", sub_store, "chat limit")
    server._consume_user_quota(owner_id, None, "daily_chat", sub_store, "chat limit")

    response = server.list_domains_endpoint(
        x_user_id=None,
        x_premium_key=None,
        authorization=None,
        ent=ent,
        sub_store=sub_store,
    )

    assert response["entitlements"]["used_today"] == 2
    assert response["entitlements"]["remaining_today"] == 28
    assert response["entitlements"]["plan_id"] == "free"


def test_trial_subscription_only_receives_declared_feature_access(tmp_path):
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner_id = "user:" + "u" + "t" * 32
    sub_store.admin_update_subscription(
        actor="test",
        target_user_id=owner_id,
        plan_id="trial",
        period_days=30,
    )

    # Trial explicitly includes report generation and AI synthesis, not the full PRO workspaces.
    server._require_pro_access(
        owner_id, None, sub_store, "Rapport PDF", "pro_pdf_reports"
    )
    with pytest.raises(HTTPException) as denied:
        server._require_pro_access(
            owner_id, None, sub_store, "Espace Marché PRO", "market_pro"
        )
    assert denied.value.status_code == 403

    with pytest.raises(HTTPException) as denied_agro:
        server._require_pro_access(
            owner_id, None, sub_store, "Agronome PRO", "agro_pro"
        )
    assert denied_agro.value.status_code == 403


def test_premium_subscription_receives_domain_features(tmp_path):
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner_id = "user:" + "u" + "p" * 32
    sub_store.admin_update_subscription(
        actor="test",
        target_user_id=owner_id,
        plan_id="premium",
        period_days=30,
    )

    for feature in (
        "advanced_analytics",
        "agro_pro",
        "market_pro",
        "market_intel_pro",
        "credit_passport_pro",
        "data_exports",
        "pro_pdf_reports",
    ):
        server._require_pro_access(
            owner_id, None, sub_store, feature, feature
        )


def test_partner_premium_key_bypasses_plan_feature_gate(monkeypatch):
    monkeypatch.setattr(
        server,
        "settings",
        replace(server.settings, premium_api_keys="pro-key-1234567890"),
    )
    server._require_pro_access(
        None,
        "pro-key-1234567890",
        None,
        "Espace Marché PRO",
        "market_pro",
    )

def test_project_idempotency_key_cannot_bypass_active_project_limit(tmp_path):
    store = ProjectStore(
        db_path=str(tmp_path / "projects.db"),
        artifacts_dir=str(tmp_path / "artifacts"),
    )
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    owner_id = "user:" + "u" + "i" * 32

    original = server.create_project_endpoint(
        server.ProjectCreateRequest(
            name="Projet idempotent",
            idempotency_key="retry-original",
        ),
        owner_id=owner_id,
        x_premium_key=None,
        store=store,
        sub_store=sub_store,
    )
    for index in range(4):
        server.create_project_endpoint(
            server.ProjectCreateRequest(name=f"Projet supplémentaire {index + 1}"),
            owner_id=owner_id,
            x_premium_key=None,
            store=store,
            sub_store=sub_store,
        )

    # Replaying the same request returns its original resource at the cap.
    replay = server.create_project_endpoint(
        server.ProjectCreateRequest(
            name="Projet idempotent",
            idempotency_key="retry-original",
        ),
        owner_id=owner_id,
        x_premium_key=None,
        store=store,
        sub_store=sub_store,
    )
    assert replay["project_id"] == original["project_id"]

    # A new key is a new project request and cannot bypass the free-plan limit.
    with pytest.raises(HTTPException) as exc:
        server.create_project_endpoint(
            server.ProjectCreateRequest(
                name="Projet de trop",
                idempotency_key="fresh-key-bypass-attempt",
            ),
            owner_id=owner_id,
            x_premium_key=None,
            store=store,
            sub_store=sub_store,
        )
    assert exc.value.status_code == 429
    assert len(store.list_projects(owner_id, include_archived=False)) == 5


def test_rag_search_consumes_account_daily_rag_quota_even_on_cache_hits(tmp_path, monkeypatch):
    from uuid import uuid4

    owner_id = "user:" + "u" + "r" * 32
    sub_store = SubscriptionStore(db_path=str(tmp_path / "billing.db"))
    monkeypatch.setattr(server, "_resolve_owner_id_optional", lambda **kwargs: owner_id)

    class FakeRag:
        calls = 0

        def search(self, query, *, top_k, filters=None):
            self.calls += 1
            return []

    rag = FakeRag()
    payload = server.RagSearchRequest(query=f"quota-regression-{uuid4().hex}", top_k=1)

    for _ in range(20):
        server.rag_hybrid_search_endpoint(
            payload,
            rag=rag,
            x_user_id=None,
            x_premium_key=None,
            authorization=None,
            sub_store=sub_store,
        )

    # Every request consumes quota, even when the shared public-result cache hits.
    assert rag.calls == 1
    with pytest.raises(HTTPException) as denied:
        server.rag_hybrid_search_endpoint(
            payload,
            rag=rag,
            x_user_id=None,
            x_premium_key=None,
            authorization=None,
            sub_store=sub_store,
        )
    assert denied.value.status_code == 429

    billing = sub_store.get_usage_summary(owner_id)
    assert billing["quotas"]["daily_rag"]["used"] == 20
    assert billing["quotas"]["daily_document_ingest"]["used"] == 0


def test_anonymous_rag_search_keeps_public_access_without_account_quota(monkeypatch, tmp_path):
    monkeypatch.setattr(server, "_resolve_owner_id_optional", lambda **kwargs: None)

    class FakeRag:
        def search(self, query, *, top_k, filters=None):
            return []

    result = server.rag_hybrid_search_endpoint(
        server.RagSearchRequest(query="anonymous-public-rag-quota-check", top_k=1),
        rag=FakeRag(),
        x_user_id=None,
        x_premium_key=None,
        authorization=None,
        sub_store=SubscriptionStore(db_path=str(tmp_path / "billing.db")),
    )
    assert result["hits"] == []
    assert result["cached"] is False

