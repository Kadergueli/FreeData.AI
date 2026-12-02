from pathlib import Path


def test_public_rag_lexical_migration_keeps_rls_and_private_scope():
    migration = (
        Path(__file__).resolve().parents[1]
        / "sql"
        / "19_public_rag_lexical_fallback.sql"
    ).read_text(encoding="utf-8").lower()

    assert "security invoker" in migration
    assert "d.redistribution_ok = true" in migration
    assert "public.rag_documents" in migration
    assert "public.rag_chunks" in migration
    assert "strict_hits" in migration
    assert "relaxed_hits" in migration
    assert "not exists (select 1 from strict_hits)" in migration
    assert "grant execute" in migration
    assert "from public" in migration


def test_public_rag_lexical_migration_does_not_reference_private_documents():
    migration = (
        Path(__file__).resolve().parents[1]
        / "sql"
        / "19_public_rag_lexical_fallback.sql"
    ).read_text(encoding="utf-8").lower()

    assert "freedata_app" not in migration
    assert "user_documents" not in migration
    assert "owner_id" not in migration
