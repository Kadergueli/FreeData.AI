import pytest

from fastapi import HTTPException

from api import server


class _WorkingDocumentStore:
    def retrieve_for_owner(self, owner_id, query, *, project_id=None, top_k=5):
        assert owner_id == "owner-1"
        assert query == "Résume mon PDF"
        assert project_id is None
        assert top_k == 5
        return [{"doc_id": "doc-1", "content": "Contenu du document"}]


class _FailingDocumentStore:
    def retrieve_for_owner(self, *args, **kwargs):
        raise RuntimeError("private storage is unavailable")


def test_explicit_private_document_queries_are_recognized_in_french_and_english():
    assert server._is_explicit_private_document_query("Résume mon PDF")
    assert server._is_explicit_private_document_query("Que dit le document que j'ai importé ?")
    assert server._is_explicit_private_document_query("Summarize my uploaded document")
    assert not server._is_explicit_private_document_query("Explique la marge EBITDA")
    assert not server._is_explicit_private_document_query("Prépare un business plan agricole")


def test_private_retrieval_returns_ok_when_matching_chunks_exist(monkeypatch):
    monkeypatch.setattr(server, "UserDocumentStore", _WorkingDocumentStore)

    chunks, status = server._retrieve_private_chunks(
        _WorkingDocumentStore(), "owner-1", "Résume mon PDF", None
    )

    assert status == "ok"
    assert chunks == [{"doc_id": "doc-1", "content": "Contenu du document"}]


def test_private_retrieval_distinguishes_no_relevant_evidence_from_provider_failure(monkeypatch):
    class EmptyDocumentStore:
        def retrieve_for_owner(self, *args, **kwargs):
            return []

    monkeypatch.setattr(server, "UserDocumentStore", EmptyDocumentStore)
    chunks, status = server._retrieve_private_chunks(
        EmptyDocumentStore(), "owner-1", "Résume mon PDF", None
    )
    assert chunks == []
    assert status == "no_relevant_evidence"

    monkeypatch.setattr(server, "UserDocumentStore", _FailingDocumentStore)
    chunks, status = server._retrieve_private_chunks(
        _FailingDocumentStore(), "owner-1", "Résume mon PDF", None
    )
    assert chunks == []
    assert status == "retrieval_unavailable"


def test_private_retrieval_requires_an_owner_for_private_scope(monkeypatch):
    monkeypatch.setattr(server, "UserDocumentStore", _WorkingDocumentStore)

    chunks, status = server._retrieve_private_chunks(
        _WorkingDocumentStore(), None, "Résume mon PDF", None
    )

    assert chunks == []
    assert status == "owner_unavailable"


def _prepare_private_document_request(monkeypatch, doc_store, owner_id="owner-1"):
    monkeypatch.setattr(server, "_resolve_owner_id_optional", lambda **kwargs: owner_id)
    monkeypatch.setattr(server, "_assert_project_owned", lambda *args: None)
    monkeypatch.setattr(server, "_consume_user_quota", lambda *args: None)
    return server._prepare_chat_context(
        server.ChatRequest(message="Résume mon PDF"),
        x_premium_key=None,
        x_user_id=None,
        authorization=None,
        sub_store=None,
        doc_store=doc_store,
        project_store=None,
    )


def test_explicit_private_document_request_returns_503_when_store_fails(monkeypatch):
    monkeypatch.setattr(server, "UserDocumentStore", _FailingDocumentStore)

    with pytest.raises(HTTPException) as exc:
        _prepare_private_document_request(monkeypatch, _FailingDocumentStore())

    assert exc.value.status_code == 503
    assert "recherche dans vos documents" in exc.value.detail.lower()


def test_explicit_private_document_request_requires_authentication(monkeypatch):
    monkeypatch.setattr(server, "UserDocumentStore", _WorkingDocumentStore)

    with pytest.raises(HTTPException) as exc:
        _prepare_private_document_request(monkeypatch, _WorkingDocumentStore(), owner_id=None)

    assert exc.value.status_code == 401


def test_explicit_private_document_request_does_not_fall_through_to_public_rag(monkeypatch):
    class EmptyDocumentStore:
        def retrieve_for_owner(self, *args, **kwargs):
            return []

    monkeypatch.setattr(server, "UserDocumentStore", EmptyDocumentStore)

    with pytest.raises(HTTPException) as exc:
        _prepare_private_document_request(monkeypatch, EmptyDocumentStore())

    assert exc.value.status_code == 404
    assert "documents personnels" in exc.value.detail.lower()


@pytest.mark.parametrize(
    ("owner_id", "retrieval_status", "expected_status"),
    [
        (None, "owner_unavailable", 401),
        ("owner-1", "retrieval_unavailable", 503),
        ("owner-1", "no_relevant_evidence", 404),
    ],
)
def test_shared_private_retrieval_guard_preserves_failure_statuses(
    owner_id, retrieval_status, expected_status
):
    with pytest.raises(HTTPException) as exc:
        server._enforce_private_document_retrieval("Résume mon PDF", retrieval_status)

    assert exc.value.status_code == expected_status


def test_shared_private_retrieval_guard_does_not_block_normal_chat():
    server._enforce_private_document_retrieval(
        "Explique la marge EBITDA", "retrieval_unavailable"
    )


@pytest.mark.parametrize(
    "profile", ["agricultural_trading", "agricultural_production"]
)
def test_structured_business_study_context_is_recognized(profile):
    assert server._is_structured_business_study_context(
        {
            "context_version": 1,
            "project_profile": profile,
            "product_activity": {"activity_type": "simulator"},
        }
    )


def test_unrelated_or_incomplete_context_is_not_routed_as_business_study():
    assert not server._is_structured_business_study_context(None)
    assert not server._is_structured_business_study_context(
        {"project_profile": "general", "product_activity": {}}
    )
    assert not server._is_structured_business_study_context(
        {"project_profile": "agricultural_trading"}
    )
