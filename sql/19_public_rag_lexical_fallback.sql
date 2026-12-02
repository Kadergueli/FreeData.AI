-- FreeData.AI — lexical fallback for the approved public RAG corpus.
-- Run after sql/16_public_rag.sql. Uses the same RLS-protected public tables;
-- private user documents remain in the isolated owner-scoped store.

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
            websearch_to_tsquery('simple', COALESCE(query_text, '')) AS strict_query,
            to_tsquery(
                'simple',
                COALESCE((
                    SELECT string_agg(token, ' | ')
                    FROM (
                        SELECT DISTINCT token
                        FROM regexp_split_to_table(
                            lower(COALESCE(query_text, '')),
                            '[^[:alnum:]]+'
                        ) AS token
                        WHERE length(token) >= 3
                          AND token NOT IN (
                              'the', 'and', 'for', 'with', 'from', 'that', 'this',
                              'les', 'des', 'une', 'pour', 'avec', 'sur', 'dans',
                              'que', 'qui', 'est', 'sont', 'du', 'der', 'par',
                              'pas', 'aux', 'ses', 'son', 'sa', 'leur', 'leurs'
                          )
                    ) AS terms
                ), '')
            ) AS relaxed_query
    ),
    strict_matches AS MATERIALIZED (
        SELECT
            d.titre,
            d.editeur,
            c.page,
            d.url_source,
            c.content,
            ts_rank_cd(to_tsvector('simple', c.content), query.strict_query)::double precision AS similarity
        FROM public.rag_chunks c
        JOIN public.rag_documents d ON d.id = c.document_id
        CROSS JOIN query
        WHERE d.redistribution_ok = true
          AND numnode(query.strict_query) > 0
          AND to_tsvector('simple', c.content) @@ query.strict_query
        ORDER BY similarity DESC, d.titre ASC, c.page ASC, c.chunk_index ASC
        LIMIT LEAST(GREATEST(COALESCE(match_count, 6), 1), 20)
    ),
    relaxed_matches AS MATERIALIZED (
        SELECT
            d.titre,
            d.editeur,
            c.page,
            d.url_source,
            c.content,
            (
                ts_rank_cd(to_tsvector('simple', c.content), query.relaxed_query) * 0.5
            )::double precision AS similarity
        FROM public.rag_chunks c
        JOIN public.rag_documents d ON d.id = c.document_id
        CROSS JOIN query
        WHERE d.redistribution_ok = true
          AND numnode(query.relaxed_query) > 0
          AND to_tsvector('simple', c.content) @@ query.relaxed_query
          AND NOT EXISTS (SELECT 1 FROM strict_matches)
        ORDER BY similarity DESC, d.titre ASC, c.page ASC, c.chunk_index ASC
        LIMIT LEAST(GREATEST(COALESCE(match_count, 6), 1), 20)
    )
    SELECT * FROM strict_matches
    UNION ALL
    SELECT * FROM relaxed_matches
    ORDER BY similarity DESC
    LIMIT LEAST(GREATEST(COALESCE(match_count, 6), 1), 20);
$$;

REVOKE ALL ON FUNCTION public.search_chunks_lexical(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.search_chunks_lexical(text, integer) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.search_chunks_lexical(text, integer) IS
    'Lexical fallback over approved public RAG chunks. SECURITY INVOKER preserves table RLS.';
