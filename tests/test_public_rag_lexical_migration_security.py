from pathlib import Path


def test_public_lexical_rag_rpc_keeps_approved_document_rls_boundary():
    sql = (
        Path(__file__).resolve().parents[1]
        / "sql"
        / "19_public_rag_lexical_fallback.sql"
    ).read_text(encoding="utf-8")

    assert "CREATE OR REPLACE FUNCTION public.search_chunks_lexical" in sql
    assert "SECURITY INVOKER" in sql
    assert "d.redistribution_ok = true" in sql
    assert "GRANT EXECUTE ON FUNCTION public.search_chunks_lexical" in sql
    assert "CREATE INDEX IF NOT EXISTS idx_rag_chunks_content_fts" in sql
    assert "websearch_to_tsquery('simple'" in sql
    assert "relaxed_query" in sql
    assert "SECURITY DEFINER" not in sql
