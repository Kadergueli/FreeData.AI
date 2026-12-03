-- Secure RPC used by the scheduled Gold publication job to refresh the market panel.
-- The service-role key is required; public and authenticated clients cannot trigger this operation.

CREATE OR REPLACE FUNCTION public.refresh_market_panel()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_market_panel;
END;
$$;

REVOKE ALL ON FUNCTION public.refresh_market_panel() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.refresh_market_panel() FROM anon;
REVOKE ALL ON FUNCTION public.refresh_market_panel() FROM authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_market_panel() TO service_role;
