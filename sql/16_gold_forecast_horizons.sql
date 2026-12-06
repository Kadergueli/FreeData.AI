-- FreeData.AI | Six-month market forecast payload
-- Idempotent migration for existing installations.
-- The payload stores point forecasts only; no uncalibrated confidence intervals.
ALTER TABLE public.table_ml_forecasts
    ADD COLUMN IF NOT EXISTS forecast_horizons JSONB NOT NULL DEFAULT '[]'::jsonb;

COMMENT ON COLUMN public.table_ml_forecasts.forecast_horizons IS
    'Six forward monthly MA3 point forecasts derived from the latest FreeData.td source snapshot; includes horizon, target month, variant, evidence and reliability metadata. No confidence intervals.';
