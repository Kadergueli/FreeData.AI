import pandas as pd
from types import SimpleNamespace

from src import ai_agent


class _Response:
    def __init__(self, payload):
        self.payload = payload

    def raise_for_status(self):
        return None

    def json(self):
        return self.payload


def _configured_provider(monkeypatch):
    monkeypatch.setattr(
        ai_agent,
        "settings",
        SimpleNamespace(
            embed_api_key="test-key",
            supabase_url="https://supabase.example",
            supabase_key="test-anon-key",
            embed_base_url="https://embed.example",
            embed_model="jina-embeddings-v3",
        ),
    )
    return ai_agent.MarketDataProvider(pd.DataFrame(), pd.DataFrame())


def test_public_rag_reports_unavailable_when_provider_configuration_is_missing(monkeypatch):
    provider = ai_agent.MarketDataProvider(pd.DataFrame(), pd.DataFrame())
    monkeypatch.setattr(
        ai_agent,
        "settings",
        SimpleNamespace(embed_api_key="", supabase_url="", supabase_key=""),
    )

    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie prix")

    assert chunks == []
    assert status == "retrieval_unavailable"


def test_public_rag_distinguishes_an_empty_index(monkeypatch):
    provider = _configured_provider(monkeypatch)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: False)

    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie prix")

    assert chunks == []
    assert status == "no_indexed_documents"


def test_public_rag_reports_provider_failure_separately_from_no_match(monkeypatch):
    provider = _configured_provider(monkeypatch)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: True)

    def fail_request(*args, **kwargs):
        raise TimeoutError("embedding provider timeout")

    monkeypatch.setattr(ai_agent.requests, "post", fail_request)
    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie prix")

    assert chunks == []
    assert status == "retrieval_unavailable"


def test_public_rag_returns_no_relevant_evidence_when_search_succeeds_without_matches(monkeypatch):
    provider = _configured_provider(monkeypatch)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: True)
    responses = iter([
        _Response({"data": [{"embedding": [0.0] * 1024}]}),
        _Response([]),
    ])
    monkeypatch.setattr(ai_agent.requests, "post", lambda *args, **kwargs: next(responses))

    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie prix")

    assert chunks == []
    assert status == "no_relevant_evidence"


def test_public_rag_uses_lexical_fallback_when_embedding_provider_times_out(monkeypatch):
    provider = _configured_provider(monkeypatch)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: True)
    expected = [{
        "titre": "Méthodologie des prix",
        "editeur": "FreeData.td",
        "page": 2,
        "url_source": None,
        "content": "Les prix observés sont contrôlés avant agrégation.",
        "similarity": 0.42,
    }]
    calls = {"count": 0}

    def request(url, **kwargs):
        calls["count"] += 1
        if "embed.example" in url:
            raise TimeoutError("embedding provider timeout")
        assert url.endswith("/rpc/search_chunks_lexical")
        return _Response(expected)

    monkeypatch.setattr(ai_agent.requests, "post", request)
    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie des prix")

    assert chunks == expected
    assert status == "ok_lexical"
    assert calls["count"] == 2


def test_public_rag_uses_lexical_fallback_when_vector_search_has_no_match(monkeypatch):
    provider = _configured_provider(monkeypatch)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: True)
    expected = [{
        "titre": "Business plan agricole",
        "editeur": "FreeData.td",
        "page": 4,
        "url_source": None,
        "content": "Le point mort dépend des coûts et du volume commercialisable.",
        "similarity": 0.31,
    }]
    responses = iter([
        _Response({"data": [{"embedding": [0.0] * 1024}]}),
        _Response([]),
        _Response(expected),
    ])
    monkeypatch.setattr(ai_agent.requests, "post", lambda *args, **kwargs: next(responses))

    chunks, status = provider.retrieve_rag_chunks_with_status("comment calculer le point mort")

    assert chunks == expected
    assert status == "ok_lexical"
    assert chunks[0]["similarity"] == 0.31


def test_rag_evidence_response_explains_retrieval_outage_instead_of_claiming_no_match():
    agent = ai_agent.FreeDataAIAgent(pd.DataFrame(), pd.DataFrame(), pd.DataFrame())

    response = agent._rag_evidence_response(
        "Quelle est la méthodologie ?",
        [],
        retrieval_status="retrieval_unavailable",
    )

    assert response["intent"] == "rag_unavailable"
    assert response["retrieval_status"] == "retrieval_unavailable"
    assert "ne peux pas confirmer" in response["reply"].lower()
    assert response["sources"] == []


def test_status_adapter_preserves_legacy_retriever_overrides(monkeypatch):
    provider = ai_agent.MarketDataProvider(pd.DataFrame(), pd.DataFrame())
    expected = [{"content": "Passage documentaire", "similarity": 0.9}]
    monkeypatch.setattr(
        provider,
        "retrieve_rag_chunks",
        lambda query, match_count=6: expected,
    )

    chunks, status = provider.retrieve_rag_chunks_with_status("méthodologie prix")

    assert chunks == expected
    assert status == "ok"


def test_rag_evidence_response_discloses_lexical_fallback_method():
    agent = ai_agent.FreeDataAIAgent(pd.DataFrame(), pd.DataFrame(), pd.DataFrame())
    response = agent._rag_evidence_response(
        "Comment calculer le point mort ?",
        [{
            "titre": "Méthodologie",
            "editeur": "FreeData.td",
            "page": 3,
            "content": "Le point mort dépend des coûts fixes et variables.",
            "similarity": 0.3,
            "retrieval_method": "lexical",
        }],
    )

    assert response["retrieval_status"] == "ok_lexical"
    assert response["retrieval_method"] == "lexical_fallback"
    assert "correspondance lexicale de secours" in response["reply"].lower()


def test_legacy_rag_callers_inherit_retrieval_failure_status_from_list():
    agent = ai_agent.FreeDataAIAgent(pd.DataFrame(), pd.DataFrame(), pd.DataFrame())
    chunks = ai_agent._RAGChunkList([], status="retrieval_unavailable")

    response = agent._rag_evidence_response("Quelle est la méthodologie ?", chunks)

    assert response["intent"] == "rag_unavailable"
    assert response["retrieval_status"] == "retrieval_unavailable"
    assert "ne peux pas confirmer" in response["reply"].lower()


def test_local_hybrid_manifest_fallback_is_used_when_public_supabase_index_is_empty(monkeypatch):
    from src.rag_engine import HybridRAGEngine

    provider = _configured_provider(monkeypatch)
    engine = HybridRAGEngine()
    engine.add_text_document(
        "first-party-method",
        "Le point mort dépend des coûts fixes, des coûts variables et du volume commercialisable.",
        title="Méthodologie FreeData.td",
        source="FreeData.td",
        metadata={
            "titre": "Méthodologie FreeData.td",
            "editeur": "FreeData.td",
            "url_source": None,
            "redistribution_ok": True,
            "page": 1,
        },
    )
    monkeypatch.setattr(ai_agent, "_get_local_public_rag_engine", lambda: engine)
    monkeypatch.setattr(provider, "_rag_has_documents", lambda: False)

    chunks, status = provider.retrieve_rag_chunks_with_status("comment calculer le point mort")

    assert status == "ok_local_hybrid"
    assert len(chunks) == 1
    assert chunks[0]["titre"] == "Méthodologie FreeData.td"
    assert "coûts fixes" in chunks[0]["content"]


def test_local_hybrid_fallback_works_without_supabase_or_jina(monkeypatch):
    from dataclasses import replace
    from src.rag_engine import HybridRAGEngine

    provider = ai_agent.MarketDataProvider(pd.DataFrame(), pd.DataFrame())
    monkeypatch.setattr(
        ai_agent,
        "settings",
        replace(
            ai_agent.settings,
            supabase_url="",
            supabase_key="",
            embed_api_key="",
        ),
    )
    engine = HybridRAGEngine()
    engine.add_text_document(
        "first-party-commerce",
        "Le coût rendu par kg additionne le prix d'achat et les coûts unitaires explicitement retenus.",
        title="Guide des marges",
        source="FreeData.td",
        metadata={"titre": "Guide des marges", "editeur": "FreeData.td", "page": 1},
    )
    monkeypatch.setattr(ai_agent, "_get_local_public_rag_engine", lambda: engine)

    chunks, status = provider.retrieve_rag_chunks_with_status("coût rendu par kg")

    assert status == "ok_local_hybrid"
    assert chunks and chunks[0]["titre"] == "Guide des marges"


def test_local_hybrid_retrieval_is_disclosed_in_documentary_answer():
    agent = ai_agent.FreeDataAIAgent(pd.DataFrame(), pd.DataFrame(), pd.DataFrame())
    chunks = ai_agent._RAGChunkList(
        [{
            "titre": "Guide des marges",
            "editeur": "FreeData.td",
            "page": 1,
            "content": "Le coût rendu par kg additionne le prix d'achat et les coûts unitaires.",
            "similarity": 0.7,
        }],
        status="ok_local_hybrid",
        retrieval_method="local_hybrid",
    )

    response = agent._rag_evidence_response("Comment calculer le coût rendu ?", chunks)

    assert response["retrieval_status"] == "ok_local_hybrid"
    assert response["retrieval_method"] == "local_hybrid"
    assert "moteur local hybride BM25" in response["reply"]
