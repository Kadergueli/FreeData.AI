import pytest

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
