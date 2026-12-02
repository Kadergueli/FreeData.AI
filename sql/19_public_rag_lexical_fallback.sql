-- FreeData.AI — lexical fallback for the approved public RAG corpus.
-- Run after sql/16_public_rag.sql. Uses the same RLS-protected public tables;
-- private user documents remain in the isolated owner-scoped store.
-- The relaxed_query CTE below is an OR-token fallback used only when strict search has no hits.

CREATE INDEX IF NOT EXISTS idx_rag_chunks_content_fts
    ON public.rag_chunks USING gin (to_tsvector('simple', content));

CREATE OR REPLACE FUNCTION public.search_chunks_lexical(
    query_text text,
    match_count integer DEFAULT 6
)
RETURNS TABLE (
    titre text,
    editeur text,
    page integer,
    url_source text,
    content text,
    similarity double precision
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, extensions
AS $$
    WITH query AS (
        SELECT
            websearch_to_tsquery('simple', COALESCE(query_text, '')) AS strict_q,
            CASE
                WHEN trim(COALESCE(query_text, '')) = '' THEN ''::tsquery
                ELSE to_tsquery(
                    'simple',
                    array_to_string(
                        array_remove(
                            regexp_split_to_array(
                                trim(regexp_replace(lower(query_text), '[^[:alnum:][:space:]]', ' ', 'g')),
                                '[[:space:]]+'
                            ),
                            ''
                        ),
                        ' | '
                    )
                )
            END AS relaxed_q
    ),
    approved AS (
        SELECT d.titre, d.editeur, c.page, d.url_source, c.content,
               c.chunk_index, to_tsvector('simple', c.content) AS document_tsv
        FROM public.rag_chunks c
        JOIN public.rag_documents d ON d.id = c.document_id
        WHERE d.redistribution_ok = true
    ),
    strict_hits AS (
        SELECT a.*, ts_rank_cd(a.document_tsv, q.strict_q)::double precision AS score
        FROM approved a CROSS JOIN query q
        WHERE numnode(q.strict_q) > 0
          AND a.document_tsv @@ q.strict_q
    ),
    relaxed_hits AS (
        SELECT a.*, ts_rank_cd(a.document_tsv, q.relaxed_q)::double precision AS score
        FROM approved a CROSS JOIN query q
        WHERE numnode(q.relaxed_q) > 0
          AND a.document_tsv @@ q.relaxed_q
          AND NOT EXISTS (SELECT 1 FROM strict_hits)
    ),
    selected AS (
        SELECT * FROM strict_hits
        UNION ALL
        SELECT * FROM relaxed_hits
    )
    SELECT
        s.titre, s.editeur, s.page, s.url_source, s.content, s.score
    FROM selected s
    ORDER BY s.score DESC, s.titre ASC, s.page ASC, s.chunk_index ASC
    LIMIT LEAST(GREATEST(COALESCE(match_count, 6), 1), 20);
$$;

REVOKE ALL ON FUNCTION public.search_chunks_lexical(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_chunks_lexical(text, integer) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.search_chunks_lexical(text, integer) IS
    'Lexical fallback over approved public RAG chunks: strict phrase/query first, OR-token fallback only when strict search has no hits. SECURITY INVOKER preserves table RLS.';
