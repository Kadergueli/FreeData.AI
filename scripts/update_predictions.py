"""
Script d'automatisation mensuelle post-collecte (MarketsAgent -> table_public -> Gold).
Met à jour table_ml_forecasts et table_ml_credit_passport sur Supabase.

Le modèle (src/forecasting.py, src/credit_passport.py) est utilisé tel quel : ce script
ne fait que l'exécuter et publier ses sorties.
"""
import json
import os
import sys
from datetime import datetime, timezone

import numpy as np
import pandas as pd
import requests

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from src.config import settings
from src.data_loader import load_clean_markets
from src.forecasting import build_six_month_ma3_forecasts, run_forecasting_pipeline
from src.credit_passport import compute_credit_passport

FORECAST_SRC_COLS = [
    "source", "province", "market_name", "commodity_std",
    "last_observed_month", "value", "forecast_month",
    "forecast_t1", "ci_low_80", "ci_high_80", "hist_mae",
    "predicted_price", "deviation_pct", "forecast_quality", "interval_status", "forecast_horizons",
]

PASSPORT_COLS = [
    "province", "commodity_std", "credit_score", "grade",
    "ltv_ratio", "policy_recommendation",
    "s_stability", "s_drawdown", "s_logistics", "s_coverage",
    "median_price", "cv_pct", "max_drawdown_pct", "obs_months",
]


def build_exports(forecast_df, passport_df):
    """Sélectionne/renomme les colonnes à publier. Fonction pure (testable)."""
    forecast_export = forecast_df.copy()
    if "forecast_horizons" not in forecast_export.columns:
        forecast_export["forecast_horizons"] = [[] for _ in range(len(forecast_export))]
    fc_export = forecast_export[FORECAST_SRC_COLS].rename(columns={"value": "last_observed_price"})
    cp_export = passport_df[PASSPORT_COLS].copy()
    return fc_export, cp_export


def _validate_forecast_horizon_payload(last_month, horizon_rows):
    """Valide le payload optionnel multi-mois d'une série."""
    if not isinstance(horizon_rows, list):
        raise ValueError("forecast_horizons doit être une liste JSON.")
    by_variant = {}
    for item in horizon_rows:
        if not isinstance(item, dict):
            raise ValueError("Entrée de projection invalide.")
        horizon = int(item.get("horizon", 0))
        price = pd.to_numeric(item.get("predicted_price"), errors="coerce")
        target_month = str(item.get("forecast_month", ""))
        if horizon < 1 or not np.isfinite(price) or price <= 0:
            raise ValueError("Horizon ou prix multi-mois invalide.")
        source_month = str(item.get("last_observed_month", ""))
        try:
            source_period = pd.Period(source_month, freq="M")
            row_last_period = pd.Period(str(last_month), freq="M")
            actual_month = pd.Period(target_month, freq="M")
            if source_period != row_last_period:
                raise ValueError("Mois source de la projection différent de la dernière observation Gold.")
            expected_month = source_period + horizon
        except (TypeError, ValueError):
            raise ValueError("Mois source ou cible multi-mois invalide.")
        if actual_month != expected_month or str(actual_month) != target_month:
            raise ValueError("Mois cible incohérent avec l'horizon.")
        if item.get("method") != "MA3" or item.get("reliability_status") not in ("caution", "limited_evidence"):
            raise ValueError("Méthode ou fiabilité multi-mois non reconnue.")
        variant = str(item.get("commodity_source_label") or "")
        by_variant.setdefault(variant, []).append((horizon, target_month, source_month))
    for variant, items in by_variant.items():
        if len(items) != 6:
            raise ValueError(f"La variante {variant} ne contient pas six horizons.")
        horizons = [item[0] for item in items]
        months = [item[1] for item in items]
        source_months = {item[2] for item in items}
        if len(source_months) != 1:
            raise ValueError("Mois source incohérent pour une variante.")
        if horizons != list(range(horizons[0], horizons[0] + 6)):
            raise ValueError("Horizons non consécutifs.")
        if any(pd.Period(months[i], freq="M") + 1 != pd.Period(months[i + 1], freq="M") for i in range(5)):
            raise ValueError("Mois cibles non consécutifs.")


def sanitize_optional_forecast_horizons(forecast_df):
    """Efface les projections invalides sans bloquer la publication T+1."""
    cleaned = forecast_df.copy(deep=True)
    if "forecast_horizons" not in cleaned.columns:
        cleaned["forecast_horizons"] = [[] for _ in range(len(cleaned))]
    warnings = []
    for index, row in cleaned.iterrows():
        try:
            _validate_forecast_horizon_payload(
                row.get("last_observed_month"), row.get("forecast_horizons")
            )
        except (TypeError, ValueError, OverflowError) as exc:
            cleaned.at[index, "forecast_horizons"] = []
            warnings.append(f"Série {index}: {exc}")
    for warning in warnings:
        print(f"[WARN] Projection multi-mois ignorée; T+1 conservé. {warning}")
    return cleaned, warnings


def validate_pipeline_outputs(kg_df, forecast_df, passport_df):
    """Bloque la publication si l'entrée ou une sortie Gold est vide/incohérente."""
    if kg_df is None or kg_df.empty:
        raise ValueError("Publication annulée : aucune observation marché chargée.")

    required_input = {"year_month", "value", "source", "province", "market_name", "commodity_std"}
    missing_input = required_input - set(kg_df.columns)
    if missing_input:
        raise ValueError(f"Publication annulée : colonnes d'entrée absentes : {sorted(missing_input)}")

    values = pd.to_numeric(kg_df["value"], errors="coerce").to_numpy(dtype=float)
    if not np.isfinite(values).all() or (values <= 0).any():
        raise ValueError("Publication annulée : prix d'entrée non finis ou non positifs.")

    if forecast_df is None or forecast_df.empty:
        raise ValueError("Publication annulée : aucune prévision produite.")
    if passport_df is None or passport_df.empty:
        raise ValueError("Publication annulée : aucun Credit Passport produit.")

    missing_forecasts = set(FORECAST_SRC_COLS) - set(forecast_df.columns)
    missing_passports = set(PASSPORT_COLS) - set(passport_df.columns)
    if missing_forecasts:
        raise ValueError(f"Publication annulée : colonnes prévisions absentes : {sorted(missing_forecasts)}")
    for last_month, horizon_rows in zip(forecast_df["last_observed_month"], forecast_df["forecast_horizons"]):
        _validate_forecast_horizon_payload(last_month, horizon_rows)
    if missing_passports:
        raise ValueError(f"Publication annulée : colonnes Credit Passport absentes : {sorted(missing_passports)}")

    forecast_keys = ["source", "province", "market_name", "commodity_std"]
    if forecast_df[forecast_keys].isna().any().any() or forecast_df.duplicated(forecast_keys).any():
        raise ValueError("Publication annulée : clés de prévision nulles ou dupliquées.")

    for col in ("forecast_t1", "ci_low_80", "ci_high_80", "hist_mae", "value"):
        vals = pd.to_numeric(forecast_df[col], errors="coerce").to_numpy(dtype=float)
        if not np.isfinite(vals).all():
            raise ValueError(f"Publication annulée : valeurs non finies dans {col}.")
    if (pd.to_numeric(forecast_df["forecast_t1"], errors="coerce") <= 0).any():
        raise ValueError("Publication annulée : prévisions non positives.")
    if (forecast_df["ci_low_80"] > forecast_df["ci_high_80"]).any():
        raise ValueError("Publication annulée : intervalle de prévision inversé.")
    if (forecast_df["forecast_t1"] < forecast_df["ci_low_80"]).any() or (
        forecast_df["forecast_t1"] > forecast_df["ci_high_80"]
    ).any():
        raise ValueError("Publication annulée : prévision située hors de son intervalle.")

    for last_month, target_month in zip(forecast_df["last_observed_month"], forecast_df["forecast_month"]):
        if pd.Period(str(target_month), freq="M") != pd.Period(str(last_month), freq="M") + 1:
            raise ValueError("Publication annulée : une prévision n'est pas exactement à T+1.")

    passport_keys = ["province", "commodity_std"]
    if passport_df[passport_keys].isna().any().any() or passport_df.duplicated(passport_keys).any():
        raise ValueError("Publication annulée : clés Credit Passport nulles ou dupliquées.")
    scores = pd.to_numeric(passport_df["credit_score"], errors="coerce").to_numpy(dtype=float)
    if not np.isfinite(scores).all() or ((scores < 0) | (scores > 100)).any():
        raise ValueError("Publication annulée : score Credit Passport hors de [0, 100].")

    return {
        "input_rows": int(len(kg_df)),
        "forecast_rows": int(len(forecast_df)),
        "passport_rows": int(len(passport_df)),
        "latest_input_month": str(kg_df["year_month"].max()),
    }



def prepare_market_forecast_inputs(raw_df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Separate the legacy T+1 grain from variant-aware six-month inputs."""
    clean_keys = ["source", "province", "market_name", "commodity_std", "year_month"]
    missing = set(clean_keys + ["value"]) - set(raw_df.columns)
    if missing:
        raise ValueError(f"Colonnes marché absentes : {sorted(missing)}")

    valid_rows = raw_df.dropna(subset=clean_keys + ["value"]).copy()
    horizon_clean_df = valid_rows
    if "commodity_source_label" in valid_rows.columns:
        valid_rows["commodity_source_label"] = valid_rows[
            "commodity_source_label"
        ].fillna(valid_rows["commodity_std"]).astype(str)
        series_keys = ["source", "province", "market_name", "commodity_std"]
        variant_counts = (
            valid_rows.groupby(series_keys + ["commodity_source_label"], dropna=False)
            .size()
            .rename("record_count")
            .reset_index()
        )
        # Highest record count wins for the legacy T+1 key. Ties resolve
        # lexicographically so repeated runs are deterministic.
        dominant_variants = (
            variant_counts.sort_values(
                series_keys + ["record_count", "commodity_source_label"],
                ascending=[True] * len(series_keys) + [False, True],
                kind="mergesort",
            )
            .drop_duplicates(series_keys, keep="first")
            [series_keys + ["commodity_source_label"]]
        )
        valid_rows = valid_rows.merge(
            dominant_variants, on=series_keys + ["commodity_source_label"], how="inner"
        )
        horizon_keys = clean_keys + ["commodity_source_label"]
        # Keep every valid source record for six-month MA3. The forecaster
        # computes a monthly median; deduplicating here would silently replace
        # that robust aggregation with an arbitrary last-row selection.
        horizon_clean_df = (
            horizon_clean_df.assign(
                commodity_source_label=horizon_clean_df["commodity_source_label"].fillna(
                    horizon_clean_df["commodity_std"]
                ).astype(str)
            )
            .sort_values(horizon_keys, kind="mergesort")
            .reset_index(drop=True)
        )

    clean_df = (
        valid_rows.sort_values(clean_keys, kind="mergesort")
        .drop_duplicates(clean_keys, keep="last")
        .reset_index(drop=True)
    )
    return clean_df, horizon_clean_df


def _records(df) -> list[dict]:
    """DataFrame -> liste de dicts JSON valides (NaN/inf deviennent null)."""
    return json.loads(df.to_json(orient="records"))


def _headers(extra: dict | None = None) -> dict:
    # La publication Gold doit impérativement utiliser la clé service_role dédiée.
    key = settings.supabase_service_key
    headers = {"apikey": key, "Authorization": f"Bearer {key}"}
    if extra:
        headers.update(extra)
    return headers


def _upsert_supabase_rest(table_name: str, records: list[dict], conflict_cols: str):
    base = settings.supabase_url.rstrip("/")
    endpoint = f"{base}/rest/v1/{table_name}?on_conflict={conflict_cols}"
    headers = _headers({"Content-Type": "application/json", "Prefer": "resolution=merge-duplicates"})
    chunk_size = 500
    for i in range(0, len(records), chunk_size):
        chunk = records[i : i + chunk_size]
        resp = requests.post(endpoint, headers=headers, json=chunk, timeout=30)
        resp.raise_for_status()


def _purge_stale_rest(table_name: str, run_ts: str):
    """Supprime les lignes non mises à jour par ce run, seulement après les deux upserts."""
    base = settings.supabase_url.rstrip("/")
    endpoint = f"{base}/rest/v1/{table_name}"
    resp = requests.delete(endpoint, headers=_headers(), params={"date_calcul": f"lt.{run_ts}"}, timeout=30)
    resp.raise_for_status()


def _refresh_market_panel():
    """Actualise le panneau matérialisé après la publication des nouvelles observations."""
    base = settings.supabase_url.rstrip("/")
    endpoint = f"{base}/rest/v1/rpc/refresh_market_panel"
    resp = requests.post(endpoint, headers=_headers({"Content-Type": "application/json"}), json={}, timeout=60)
    resp.raise_for_status()


def _refresh_api_if_configured():
    """Recharge l'API après le panneau ; si les identifiants manquent, le TTL reste le filet de sécurité."""
    api_url = os.getenv("API_BASE_URL", "").strip().rstrip("/")
    admin_token = settings.admin_token
    if not api_url or not admin_token:
        print("[FreeData.AI] API refresh ignoré : API_BASE_URL ou ADMIN_TOKEN absent.")
        return
    resp = requests.post(
        f"{api_url}/api/v1/refresh",
        headers={"X-Admin-Token": admin_token},
        timeout=30,
    )
    resp.raise_for_status()


def main():
    # Fail closed : interdit le chemin PostgreSQL qui tronquait les tables Gold avant insertion,
    # et interdit tout repli d'écriture vers une clé anon/publique.
    if settings.data_backend != "supabase_rest":
        raise RuntimeError(
            "Publication annulée : backend supabase_rest requis. "
            "Aucun fallback CSV/PostgreSQL n'est autorisé pour ce job."
        )
    if not settings.supabase_service_key:
        raise RuntimeError(
            "Publication annulée : SUPABASE_SERVICE_ROLE_KEY est obligatoire pour écrire les tables Gold."
        )

    print(f"[FreeData.AI] Démarrage du pipeline Gold (Backend: {settings.data_backend})...")
    raw_kg_df = load_clean_markets()
    kg_df, horizon_kg_df = prepare_market_forecast_inputs(raw_kg_df)
    print(
        f"[FreeData.AI] {len(kg_df)} observations au grain historique chargées "
        f"({len(horizon_kg_df)} observations avec variantes pour l'horizon six mois)."
    )

    # T+1 and Credit Passport keep the established base-series/month grain.
    _, forecast_df = run_forecasting_pipeline(kg_df)
    # Six-month MA3 uses the same source snapshot while retaining distinct product labels.
    horizon_df = build_six_month_ma3_forecasts(
        horizon_kg_df, months_ahead=6, max_horizon=8, min_history=18
    )
    forecast_keys = ["source", "province", "market_name", "commodity_std"]
    if not horizon_df.empty:
        forecast_df = forecast_df.merge(
            horizon_df, on=forecast_keys, how="left", validate="one_to_one"
        )
    else:
        forecast_df["forecast_horizons"] = [[] for _ in range(len(forecast_df))]
    forecast_df["forecast_horizons"] = forecast_df["forecast_horizons"].apply(
        lambda value: value if isinstance(value, list) else value
    )
    # Multi-month projections are optional research output. A malformed path
    # is cleared per series; it must never cancel the established T+1 pipeline.
    forecast_df, horizon_warnings = sanitize_optional_forecast_horizons(forecast_df)
    if horizon_warnings:
        print(
            f"[WARN] {len(horizon_warnings)} série(s) sans projection multi-mois valide; "
            "publication T+1 et Credit Passport poursuivie."
        )
    passport_df = compute_credit_passport(kg_df)
    checks = validate_pipeline_outputs(kg_df, forecast_df, passport_df)
    print(f"[FreeData.AI] Pré-publication validée : {checks}")

    fc_export, cp_export = build_exports(forecast_df, passport_df)
    run_ts = datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0).isoformat()
    fc_records = [dict(r, date_calcul=run_ts) for r in _records(fc_export)]
    cp_records = [dict(r, date_calcul=run_ts) for r in _records(cp_export)]

    # Les deux lots sont entièrement calculés et validés avant toute écriture.
    _upsert_supabase_rest("table_ml_forecasts", fc_records, "source,province,market_name,commodity_std")
    _upsert_supabase_rest("table_ml_credit_passport", cp_records, "province,commodity_std")

    # Le panneau est rafraîchi avant la purge : si le RPC échoue, les anciennes lignes restent disponibles.
    _refresh_market_panel()

    # Purge uniquement après le succès des deux publications et du refresh du panneau.
    _purge_stale_rest("table_ml_forecasts", run_ts)
    _purge_stale_rest("table_ml_credit_passport", run_ts)

    # Le endpoint invalide aussi le cache mémoire de l'historique marché.
    _refresh_api_if_configured()
    print(
        "[FreeData.AI] Publication Gold terminée : "
        f"{len(fc_records)} prévisions, {len(cp_records)} Credit Passports ; panneau actualisé."
    )


if __name__ == "__main__":
    main()
