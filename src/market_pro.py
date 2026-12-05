"""Marché PRO (Étape 4 / P3) : Prévisions 4 cultures avec MAPE, Watchlists & alertes, Arbitrage inter-provinces, Export CSV.

Limité aux 4 cultures validées : millet, sorghum, maize, groundnut_raw.
Toute sortie inclut source, licence, période de référence, résolution spatiale et niveau de confiance.
"""
from __future__ import annotations

import csv
import io
import math
import os
import pandas as pd
import sqlite3
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

from src import db as _db
from src.agro_engine import SUPPORTED_AGRO_CROPS


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _normalize_crop_id(raw: str) -> str:
    clean = (raw or "").strip().lower()
    if clean in SUPPORTED_AGRO_CROPS:
        return clean
    for cid, meta in SUPPORTED_AGRO_CROPS.items():
        if meta["commodity_std"].lower() == clean or meta["label_fr"].lower() == clean:
            return cid
    raise ValueError(f"Culture non supportée en Marché PRO V1 : {raw!r}. Cultures autorisées : {', '.join(SUPPORTED_AGRO_CROPS)}.")


class MarketWatchlistStore:
    """Watchlists et alertes de seuils de prix isolées par `owner_id`."""

    def __init__(
        self,
        db_path: Optional[str] = None,
        *,
        database_url: Optional[str] = None,
        schema: Optional[str] = None,
    ) -> None:
        self._pg_url = _db.resolve_backend(db_path, database_url_override=database_url)
        self._pg_schema = (
            _db.validate_schema(schema)
            if schema
            else (_db.new_test_schema(db_path) if (self._pg_url and db_path) else _db.DEFAULT_SCHEMA)
        )
        self.db_path = Path(db_path or os.getenv("FREEDATA_BILLING_DB_PATH", "data/freedata_billing.db"))
        if not self._pg_url:
            self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self):
        if self._pg_url:
            return _db.pg_connect(self._pg_url, self._pg_schema)
        conn = sqlite3.connect(str(self.db_path), timeout=15.0)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode = WAL;")
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS market_watchlists (
                    watch_id TEXT PRIMARY KEY,
                    owner_id TEXT NOT NULL,
                    crop_id TEXT NOT NULL,
                    commodity_std TEXT NOT NULL,
                    province TEXT NOT NULL DEFAULT '',
                    market_name TEXT NOT NULL DEFAULT '',
                    threshold_xaf_kg REAL NOT NULL,
                    direction TEXT NOT NULL DEFAULT 'above',
                    note TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_market_watch_owner
                    ON market_watchlists(owner_id, created_at DESC);
                """
            )
            if self._pg_url:
                _db.harden_tables(conn)

    def create_watch(
        self,
        owner_id: str,
        *,
        crop_id: str,
        threshold_xaf_kg: float,
        direction: str = "above",
        province: str = "",
        market_name: str = "",
        note: str = "",
    ) -> dict[str, Any]:
        cid = _normalize_crop_id(crop_id)
        comm = SUPPORTED_AGRO_CROPS[cid]["commodity_std"]
        dir_clean = (direction or "above").strip().lower()
        if dir_clean not in ("above", "below"):
            raise ValueError("Direction invalide ('above' ou 'below').")
        if threshold_xaf_kg <= 0:
            raise ValueError("Le seuil de prix (XAF/kg) doit être strictement positif.")
        wid = f"W-{uuid.uuid4().hex[:10].upper()}"
        now = _utc_now_iso()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO market_watchlists (
                    watch_id, owner_id, crop_id, commodity_std, province,
                    market_name, threshold_xaf_kg, direction, note, created_at
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    wid,
                    owner_id,
                    cid,
                    comm,
                    (province or "").strip()[:80],
                    (market_name or "").strip()[:80],
                    float(threshold_xaf_kg),
                    dir_clean,
                    (note or "").strip()[:240],
                    now,
                ),
            )
            row = conn.execute(
                "SELECT * FROM market_watchlists WHERE watch_id = ? AND owner_id = ?",
                (wid, owner_id),
            ).fetchone()
        return dict(row)

    def list_watches(self, owner_id: str) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM market_watchlists WHERE owner_id = ? ORDER BY created_at DESC LIMIT 100",
                (owner_id,),
            ).fetchall()
        return [dict(r) for r in rows]

    def delete_watch(self, owner_id: str, watch_id: str) -> bool:
        with self._connect() as conn:
            cur = conn.execute(
                "DELETE FROM market_watchlists WHERE watch_id = ? AND owner_id = ?",
                (watch_id, owner_id),
            )
        return (cur.rowcount or 0) > 0

    def purge_owner(self, owner_id: str) -> int:
        with self._connect() as conn:
            cur = conn.execute(
                "DELETE FROM market_watchlists WHERE owner_id = ?",
                (owner_id,),
            )
        return int(cur.rowcount or 0)


def evaluate_watchlists(watches: list[dict[str, Any]], forecast_df: Any) -> list[dict[str, Any]]:
    """Évalue chaque alerte de seuil par rapport aux prix observés/prévus actuels."""
    out: list[dict[str, Any]] = []
    has_df = forecast_df is not None and not getattr(forecast_df, "empty", True)
    for w in watches:
        item = dict(w)
        item["label_fr"] = SUPPORTED_AGRO_CROPS.get(w["crop_id"], {}).get("label_fr", w["commodity_std"])
        item["triggered"] = False
        item["current_xaf_kg"] = None
        item["predicted_xaf_kg"] = None
        item["forecast_month"] = None
        if has_df:
            sub = forecast_df[forecast_df["commodity_std"] == w["commodity_std"]]
            if w.get("province"):
                sub = sub[sub["province"].astype(str).str.lower() == w["province"].lower()]
            if w.get("market_name") and "market_name" in sub.columns:
                sub = sub[sub["market_name"].astype(str).str.lower() == w["market_name"].lower()]
            if not sub.empty:
                pred = float(sub["forecast_t1"].dropna().mean()) if "forecast_t1" in sub.columns and not sub["forecast_t1"].dropna().empty else None
                obs_col = "last_observed_price" if "last_observed_price" in sub.columns else ("value" if "value" in sub.columns else None)
                obs = float(sub[obs_col].dropna().mean()) if obs_col and not sub[obs_col].dropna().empty else None
                ref_price = pred if pred is not None else obs
                item["current_xaf_kg"] = round(obs, 1) if obs is not None else None
                item["predicted_xaf_kg"] = round(pred, 1) if pred is not None else None
                if "forecast_month" in sub.columns and not sub["forecast_month"].dropna().empty:
                    item["forecast_month"] = str(sub["forecast_month"].dropna().iloc[0])
                if ref_price is not None:
                    thr = float(w["threshold_xaf_kg"])
                    item["triggered"] = (ref_price >= thr) if w["direction"] == "above" else (ref_price <= thr)
        out.append(item)
    return out


def build_validated_forecasts_overview(forecast_df: Any, track_record: Optional[dict[str, Any]] = None) -> list[dict[str, Any]]:
    """Prévisions Delta-Ridge ML sur les 4 cultures validées avec affichage obligatoire du MAPE historique."""
    if forecast_df is None or getattr(forecast_df, "empty", True):
        return []
    tr = track_record or {}
    items: list[dict[str, Any]] = []
    obs_col = "last_observed_price" if "last_observed_price" in forecast_df.columns else ("value" if "value" in forecast_df.columns else None)
    for crop_id, meta in SUPPORTED_AGRO_CROPS.items():
        comm = meta["commodity_std"]
        sub = forecast_df[forecast_df["commodity_std"] == comm]
        if sub.empty:
            continue
        pred_avg = float(sub["forecast_t1"].dropna().mean()) if "forecast_t1" in sub.columns and not sub["forecast_t1"].dropna().empty else None
        obs_avg = float(sub[obs_col].dropna().mean()) if obs_col and not sub[obs_col].dropna().empty else None
        fc_month = str(sub["forecast_month"].dropna().iloc[0]) if "forecast_month" in sub.columns and not sub["forecast_month"].dropna().empty else None
        rec = tr.get(comm) or {}
        mape_pct = rec.get("mape_pct") if rec.get("mape_pct") is not None else rec.get("MAPE_pct")
        items.append({
            "crop_id": crop_id,
            "commodity_std": comm,
            "label_fr": meta["label_fr"],
            "series_count": int(len(sub)),
            "provinces_count": int(sub["province"].nunique()) if "province" in sub.columns else 0,
            "last_observed_xaf_kg": round(obs_avg, 1) if obs_avg is not None else None,
            "predicted_xaf_kg": round(pred_avg, 1) if pred_avg is not None else None,
            "forecast_month": fc_month,
            "historical_mape_pct": round(float(mape_pct), 2) if isinstance(mape_pct, (int, float)) else None,
            "vs_naive_pct": rec.get("vs_naive_pct"),
            "backtest_verdict": rec.get("verdict"),
            "source": "PAM-WFP (prévision FreeData.AI, sans NASA POWER)",
            "license": "Attribution Required (FreeData.td)",
            "spatial_resolution": "market_province",
            "confidence_level": "ML_Backtested_70_30",
        })
    return items


def compute_inter_province_arbitrage(
    forecast_df: Any,
    *,
    crop_id: Optional[str] = None,
    min_spread_xaf: float = 15.0,
    limit: int = 12,
) -> list[dict[str, Any]]:
    """Calcule les meilleurs écarts de prix entre provinces (excédentaire -> déficitaire) sur les 4 cultures."""
    if forecast_df is None or getattr(forecast_df, "empty", True):
        return []
    required = {"province", "forecast_t1", "forecast_month", "commodity_std"}
    if not required.issubset(set(forecast_df.columns)):
        return []
    target_crops = [_normalize_crop_id(crop_id)] if crop_id else list(SUPPORTED_AGRO_CROPS)
    opportunities: list[dict[str, Any]] = []
    for cid in target_crops:
        meta = SUPPORTED_AGRO_CROPS[cid]
        sub = forecast_df[forecast_df["commodity_std"] == meta["commodity_std"]].copy()
        if sub.empty:
            continue
        sub["forecast_t1"] = pd.to_numeric(sub["forecast_t1"], errors="coerce")
        sub["forecast_month"] = sub["forecast_month"].astype(str).str.strip()
        sub = sub[
            sub["forecast_t1"].notna()
            & (sub["forecast_t1"] > 0)
            & sub["forecast_month"].str.match(r"^\d{4}-\d{2}$", na=False)
        ]
        if sub.empty:
            continue
        shared_months = (
            sub.groupby("forecast_month")["province"]
            .nunique(dropna=True)
            .loc[lambda counts: counts >= 2]
            .index.astype(str)
            .tolist()
        )
        if not shared_months:
            continue
        fc_month = max(shared_months)
        sub = sub[sub["forecast_month"] == fc_month]
        by_prov = sub.groupby("province")["forecast_t1"].mean().dropna()
        if len(by_prov) < 2:
            continue
        origin_prov = str(by_prov.idxmin())
        dest_prov = str(by_prov.idxmax())
        origin_px = float(by_prov.min())
        dest_px = float(by_prov.max())
        spread = dest_px - origin_px
        if spread < min_spread_xaf or origin_px <= 0:
            continue
        opportunities.append({
            "crop_id": cid,
            "label_fr": meta["label_fr"],
            "commodity_std": meta["commodity_std"],
            "origin_province": origin_prov,
            "dest_province": dest_prov,
            "origin_predicted_xaf_kg": round(origin_px, 1),
            "dest_predicted_xaf_kg": round(dest_px, 1),
            "spread_xaf_kg": round(spread, 1),
            "spread_pct": round(spread / origin_px * 100.0, 1),
            "forecast_month": fc_month,
            "source": "PAM-WFP (prévision FreeData.AI)",
            "license": "Attribution Required (FreeData.td)",
            "note": "Écart brut hors coût de transport et pertes logistiques.",
        })
    opportunities.sort(key=lambda o: o["spread_xaf_kg"], reverse=True)
    return opportunities[:limit]


def export_validated_forecasts_csv(
    forecast_df: Any,
    track_record: Optional[dict[str, Any]] = None,
    *,
    crop_id: Optional[str] = None,
) -> str:
    """Export CSV institutionnel des prévisions validées avec provenance, licence et MAPE."""
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow([
        "crop_id", "commodity_std", "province", "market_name", "forecast_month",
        "last_observed_xaf_kg", "predicted_xaf_kg", "historical_mape_pct",
        "source", "license", "spatial_resolution", "confidence_level",
    ])
    if forecast_df is None or getattr(forecast_df, "empty", True):
        return buf.getvalue()
    tr = track_record or {}
    target_crops = [_normalize_crop_id(crop_id)] if crop_id else list(SUPPORTED_AGRO_CROPS)
    obs_col = "last_observed_price" if "last_observed_price" in forecast_df.columns else ("value" if "value" in forecast_df.columns else None)
    for cid in target_crops:
        comm = SUPPORTED_AGRO_CROPS[cid]["commodity_std"]
        sub = forecast_df[forecast_df["commodity_std"] == comm]
        rec = tr.get(comm) or {}
        mape = rec.get("mape_pct") if rec.get("mape_pct") is not None else rec.get("MAPE_pct")
        for _, r in sub.iterrows():
            writer.writerow([
                cid,
                comm,
                r.get("province", ""),
                r.get("market_name", ""),
                r.get("forecast_month", ""),
                round(float(r[obs_col]), 1) if obs_col and r.get(obs_col) is not None else "",
                round(float(r["forecast_t1"]), 1) if r.get("forecast_t1") is not None else "",
                round(float(mape), 2) if isinstance(mape, (int, float)) else "",
                r.get("source", "PAM-WFP / FreeData.AI"),
                "Attribution Required (FreeData.td)",
                "market_province",
                "ML_Backtested_70_30",
            ])
    return buf.getvalue()


def compute_spatial_arbitrage_detailed(
    forecast_df: Any,
    track_record: Optional[dict[str, Any]],
    *,
    crop_id: str,
    transport_cost_xaf_kg: Optional[float] = None,
    tonnage: Optional[float] = None,
    limit: int = 12,
) -> dict[str, Any]:
    """Compare des prévisions provinciales sur un même mois sans assimiler un écart brut à un bénéfice."""
    cid = _normalize_crop_id(crop_id)
    meta = SUPPORTED_AGRO_CROPS[cid]
    comm = meta["commodity_std"]
    rec = (track_record or {}).get(comm) or {}
    mape = rec.get("mape_pct") if rec.get("mape_pct") is not None else rec.get("MAPE_pct")
    mape_val = round(float(mape), 2) if isinstance(mape, (int, float)) and math.isfinite(float(mape)) else None

    empty = {
        "crop_id": cid,
        "commodity_std": comm,
        "label_fr": meta["label_fr"],
        "historical_mape_pct": mape_val,
        "mape_scope": "commodity_backtest_not_route_specific",
        "forecast_month": None,
        "routes": [],
        "recommendations": [],
        "sources": [],
        "license": "Attribution Required (FreeData.td)",
        "spatial_resolution": "province_market",
        "confidence_level": "not_assessed",
        "status": "insufficient_data",
        "status_message": "Données prévisionnelles insuffisantes pour comparer les provinces.",
    }
    if forecast_df is None or getattr(forecast_df, "empty", True):
        return empty
    required = {"commodity_std", "province", "forecast_t1", "forecast_month"}
    if not required.issubset(set(forecast_df.columns)):
        return {**empty, "status_message": "Le jeu de données ne contient pas les champs de prévision et de période requis."}

    sub = forecast_df[forecast_df["commodity_std"] == comm].copy()
    if sub.empty:
        return empty
    sub["forecast_t1"] = pd.to_numeric(sub["forecast_t1"], errors="coerce")
    sub = sub[sub["forecast_t1"].notna() & (sub["forecast_t1"] > 0)]
    sub["forecast_month"] = sub["forecast_month"].astype(str).str.strip()
    sub = sub[sub["forecast_month"].str.match(r"^\d{4}-\d{2}$", na=False)]
    if sub.empty:
        return {**empty, "status_message": "Aucun prix prévisionnel valide avec un mois de référence explicite."}

    # Retenir le mois le plus récent réellement partagé par au moins deux provinces.
    # Le mois globalement le plus récent peut ne couvrir qu'une seule province alors
    # qu'une comparaison valide existe au mois précédent.
    shared_months = (
        sub.groupby("forecast_month")["province"]
        .nunique(dropna=True)
        .loc[lambda counts: counts >= 2]
        .index.astype(str)
        .tolist()
    )
    if not shared_months:
        return {
            **empty,
            "status_message": "Aucun mois de prévision commun à au moins deux provinces.",
        }
    fc_month = max(shared_months)
    sub = sub[sub["forecast_month"] == fc_month].copy()
    grouped = sub.groupby("province", dropna=True)
    by_prov = grouped["forecast_t1"].mean().dropna().sort_values()
    if len(by_prov) < 2:
        return {
            **empty,
            "forecast_month": fc_month,
            "status_message": "Au moins deux provinces doivent avoir une prévision valide pour le même mois.",
        }

    def _mean_optional(group: Any, column: str) -> Optional[float]:
        if column not in group.columns:
            return None
        values = pd.to_numeric(group[column], errors="coerce").dropna()
        values = values[values.map(lambda value: math.isfinite(float(value)))]
        return round(float(values.mean()), 1) if not values.empty else None

    prov_stats: dict[str, dict[str, Any]] = {}
    for province, group in grouped:
        price = _mean_optional(group, "forecast_t1")
        if price is None or price <= 0:
            continue
        prov_stats[str(province)] = {
            "forecast_price": price,
            "market_count": int(group["market_name"].dropna().astype(str).nunique()) if "market_name" in group.columns else int(len(group)),
            "last_observed_month": (
                str(group["last_observed_month"].dropna().astype(str).max())
                if "last_observed_month" in group.columns and not group["last_observed_month"].dropna().empty
                else None
            ),
            "ci_low": _mean_optional(group, "ci_low_80"),
            "ci_high": _mean_optional(group, "ci_high_80"),
            "sources": sorted({str(v).strip() for v in group.get("source", pd.Series(dtype=str)).dropna() if str(v).strip()}),
        }

    provinces = sorted(prov_stats.items(), key=lambda item: item[1]["forecast_price"])
    routes: list[dict[str, Any]] = []
    for i, (origin, origin_stats) in enumerate(provinces):
        for destination, destination_stats in reversed(provinces[i + 1:]):
            origin_px = origin_stats["forecast_price"]
            destination_px = destination_stats["forecast_price"]
            spread = round(destination_px - origin_px, 1)
            if spread <= 0:
                continue

            low_spread = None
            high_spread = None
            if origin_stats["ci_high"] is not None and destination_stats["ci_low"] is not None:
                low_spread = round(destination_stats["ci_low"] - origin_stats["ci_high"], 1)
            if origin_stats["ci_low"] is not None and destination_stats["ci_high"] is not None:
                high_spread = round(destination_stats["ci_high"] - origin_stats["ci_low"], 1)

            net_margin = round(spread - float(transport_cost_xaf_kg), 1) if transport_cost_xaf_kg is not None else None
            estimated_total = (
                round(net_margin * float(tonnage) * 1000.0, 0)
                if net_margin is not None and tonnage is not None
                else None
            )
            roi = (
                round((net_margin / (origin_px + float(transport_cost_xaf_kg))) * 100.0, 1)
                if net_margin is not None and origin_px + float(transport_cost_xaf_kg) > 0
                else None
            )
            robust_net = (
                round(low_spread - float(transport_cost_xaf_kg), 1)
                if low_spread is not None and transport_cost_xaf_kg is not None
                else None
            )
            if transport_cost_xaf_kg is None:
                signal = "gross_spread_only"
                recommendation = f"Écart brut de {spread:.1f} FCFA/kg. Saisir un coût réel de transport avant toute estimation de marge."
            elif net_margin is not None and net_margin <= 0:
                signal = "not_viable_after_transport"
                recommendation = f"Marge après transport déclaré : {net_margin:.1f} FCFA/kg, avant stockage, pertes, manutention et taxes."
            elif robust_net is None:
                signal = "positive_central_only_interval_unavailable"
                recommendation = f"Marge centrale après transport déclaré : {net_margin:.1f} FCFA/kg. Intervalle de prévision incomplet : résultat central uniquement."
            elif robust_net <= 0:
                signal = "uncertain_after_forecast_interval"
                recommendation = f"Marge centrale après transport : {net_margin:.1f} FCFA/kg, mais l'intervalle de prévision ne confirme pas une marge positive."
            else:
                signal = "positive_after_declared_transport"
                recommendation = f"Marge centrale et borne prudente après transport déclaré positives. Confirmer le fret, les pertes, le stockage, les taxes et la disponibilité du marché."

            sources = sorted(set(origin_stats["sources"] + destination_stats["sources"]))
            routes.append({
                "origin_province": origin,
                "dest_province": destination,
                "origin_predicted_xaf_kg": origin_px,
                "dest_predicted_xaf_kg": destination_px,
                "spread_xaf_kg": spread,
                "spread_per_100kg_bag_xaf": round(spread * 100.0),
                "spread_low_80_xaf_kg": low_spread,
                "spread_high_80_xaf_kg": high_spread,
                "transport_cost_xaf_kg": round(float(transport_cost_xaf_kg), 1) if transport_cost_xaf_kg is not None else None,
                "net_margin_xaf_kg": net_margin,
                "tonnage": tonnage,
                "estimated_net_margin_xaf": estimated_total,
                "roi_pct": roi,
                "roi_basis": "net_spread_divided_by_origin_price_plus_declared_transport" if roi is not None else None,
                "origin_market_count": origin_stats["market_count"],
                "dest_market_count": destination_stats["market_count"],
                "origin_last_observed_month": origin_stats["last_observed_month"],
                "dest_last_observed_month": destination_stats["last_observed_month"],
                "forecast_month": fc_month,
                "commercial_signal": signal,
                "recommendation": recommendation,
                "sources": sources,
                "costs_excluded": ["stockage", "pertes", "manutention", "taxes", "financement", "retours à vide"],
            })

    routes.sort(
        key=lambda route: route["net_margin_xaf_kg"] if route["net_margin_xaf_kg"] is not None else route["spread_xaf_kg"],
        reverse=True,
    )
    top_routes = routes[:max(1, min(int(limit), 50))]
    recommendations: list[str] = []
    if top_routes:
        recommendations.append("Les résultats sont des comparaisons de prix prévisionnels, pas une garantie de profit ni une validation logistique.")
        if transport_cost_xaf_kg is None:
            recommendations.append("Renseigner un coût de transport réellement obtenu avant d'interpréter une marge nette ou un ROI.")
        if tonnage is None:
            recommendations.append("Renseigner le tonnage réellement prévu pour estimer un résultat total.")
    if mape_val is not None:
        recommendations.append(f"MAPE historique global de la culture : {mape_val} %. Cette mesure n'est pas une marge d'erreur garantie pour chaque province ou corridor.")

    sources = sorted({source for route in top_routes for source in route["sources"]})
    return {
        "crop_id": cid,
        "commodity_std": comm,
        "label_fr": meta["label_fr"],
        "historical_mape_pct": mape_val,
        "mape_scope": "commodity_backtest_not_route_specific",
        "backtest_verdict": rec.get("verdict"),
        "forecast_month": fc_month,
        "routes": top_routes,
        "recommendations": recommendations,
        "sources": sources,
        "license": "Attribution Required (FreeData.td)",
        "spatial_resolution": "province_market",
        "confidence_level": "intervals_when_available",
        "status": "ok" if top_routes else "no_positive_spread",
        "status_message": None if top_routes else "Aucun écart positif entre les provinces couvertes pour cette période.",
        "transport_cost_supplied": transport_cost_xaf_kg is not None,
        "tonnage_supplied": tonnage is not None,
    }

def compute_agro_credit_passport(
    *,
    province: str,
    crop_id: str,
    area_hectares: float,
    loan_amount_xaf: float,
    hist_df: Any,
    forecast_df: Any,
    passport_df: Any,
    regional_agro_rows: list[dict[str, Any]],
    national_agro_rows: list[dict[str, Any]],
    disclaimer: str,
) -> dict[str, Any]:
    """Profil Credit Passport Agro : rendement World Bank 2020-2024, DSCR sous 3 scénarios et fréquence années sèches."""
    from src.agro_engine import build_zone_profile
    from src.agro_indicators import HUB_PROVINCE, canonical_region, national_indicator_key

    cid = _normalize_crop_id(crop_id)
    meta = SUPPORTED_AGRO_CROPS[cid]
    comm = meta["commodity_std"]

    # Résolution province <-> pôle NASA POWER
    hub = canonical_region(province)
    if hub and hub != "national":
        prov_name = HUB_PROVINCE.get(hub, province)
    else:
        prov_name = province.strip()
        hub = next((h for h, p in HUB_PROVINCE.items() if p.lower() == prov_name.lower()), None)

    # 1. Rendement céréalier national World Bank (moyenne 2020-2024)
    yield_vals = [
        float(r["value"])
        for r in national_agro_rows
        if national_indicator_key(r["indicator"]) == "cereal_yield" and 2020 <= int(r["reference_date"][:4]) <= 2024
    ]
    yield_mean_kg_ha = round(sum(yield_vals) / len(yield_vals), 1) if yield_vals else None
    est_prod_kg = round(float(area_hectares) * yield_mean_kg_ha, 1) if yield_mean_kg_ha is not None else None

    # 2. Fréquence des années sèches NASA POWER Agro (< 0.45 en juillet-août)
    dry_info = {"critical_july_aug_years": None, "observed_july_aug_years": 0, "dry_year_frequency_pct": None}
    if hub and regional_agro_rows:
        zp = build_zone_profile(hub, regional_agro_rows, national_agro_rows)
        sig = zp.get("hydric_risk_signals") or {}
        crit = sig.get("critical_july_aug_years")
        obs_y = sig.get("observed_july_aug_years") or 0
        dry_info = {
            "hub": hub,
            "critical_july_aug_years": crit,
            "observed_july_aug_years": obs_y,
            "dry_year_frequency_pct": round(crit / obs_y * 100.0, 1) if (crit is not None and obs_y > 0) else None,
        }

    # 3. Prix pour les 3 scénarios vérifiables
    stress_px: Optional[float] = None
    central_px: Optional[float] = None
    storage_px: Optional[float] = None
    if hist_df is not None and not getattr(hist_df, "empty", True):
        h_comm = hist_df[hist_df["commodity_std"] == comm]
        h_prov = h_comm[h_comm["province"].astype(str).str.lower() == prov_name.lower()]
        h_scope = h_prov if not h_prov.empty else h_comm
        if not h_scope.empty and "value" in h_scope.columns:
            storage_px = round(float(h_scope["value"].dropna().median()), 1) if not h_scope["value"].dropna().empty else None
            if "year_month" in h_scope.columns:
                recent = h_scope[h_scope["year_month"].astype(str) >= "2024-01"]
                if not recent.empty and not recent["value"].dropna().empty:
                    stress_px = round(float(recent["value"].dropna().min()), 1)
            if stress_px is None and not h_scope["value"].dropna().empty:
                stress_px = round(float(h_scope["value"].dropna().min()), 1)

    if forecast_df is not None and not getattr(forecast_df, "empty", True):
        f_comm = forecast_df[forecast_df["commodity_std"] == comm]
        f_prov = f_comm[f_comm["province"].astype(str).str.lower() == prov_name.lower()]
        f_scope = f_prov if not f_prov.empty else f_comm
        if not f_scope.empty and "forecast_t1" in f_scope.columns and not f_scope["forecast_t1"].dropna().empty:
            central_px = round(float(f_scope["forecast_t1"].dropna().mean()), 1)

    def _scenario(name: str, desc: str, px: Optional[float]) -> dict[str, Any]:
        rev = round(est_prod_kg * px, 0) if (est_prod_kg is not None and px is not None) else None
        ratio = round(rev / float(loan_amount_xaf), 2) if (rev is not None and loan_amount_xaf > 0) else None
        return {
            "scenario": name,
            "description": desc,
            "price_xaf_kg": px,
            "estimated_revenue_xaf": rev,
            "gross_revenue_to_loan_ratio": ratio,
            "dscr": ratio,
            "ratio_definition": "Ratio CA brut estimé / capital prêté (indicatif, hors OPEX et intérêts)",
        }

    scenarios = [
        _scenario("stress_floor", "Plancher de stress (prix min observé 2024–2026)", stress_px),
        _scenario("central_ml", "Scénario central (prévision ML t+1)", central_px),
        _scenario("storage_90d", "Arbitrage stockage 90 jours (médiane historique)", storage_px),
    ]

    # 4. Score Credit Passport existant si disponible
    cp_match = None
    if passport_df is not None and not getattr(passport_df, "empty", True):
        p_sub = passport_df[
            (passport_df["commodity_std"] == comm)
            & (passport_df["province"].astype(str).str.lower() == prov_name.lower())
        ]
        if not p_sub.empty:
            r0 = p_sub.iloc[0]
            cp_match = {
                "credit_score": float(r0["credit_score"]) if "credit_score" in r0 else None,
                "risk_grade": (
                    str(r0["grade"])
                    if "grade" in r0 and r0["grade"] is not None
                    else (str(r0["risk_grade"]) if "risk_grade" in r0 and r0["risk_grade"] is not None else None)
                ),
                "ltv_ratio": float(r0["ltv_ratio"]) if "ltv_ratio" in r0 else None,
            }

    loan_val = float(loan_amount_xaf)
    tranche_1 = round(loan_val * 0.60)
    tranche_2 = round(loan_val - tranche_1)
    repayment_schedule = [
        {"period": "Mois 1 à 5 (Cycle cultural)", "installment_xaf": 0, "share_pct": 0, "note": "Différé saisonnier (semis, entretien, récolte)"},
        {"period": "Mois 6 (Post-récolte immédiate)", "installment_xaf": tranche_1, "share_pct": 60, "note": "Remboursement principal après battage/vente initiale"},
        {"period": "Mois 8 (Fenêtre stockage +60 j)", "installment_xaf": tranche_2, "share_pct": 40, "note": "Solde sur arbitrage prix post-récolte"},
    ]

    return {
        "profile": "agro",
        "province": prov_name,
        "crop_id": cid,
        "commodity_std": comm,
        "label_fr": meta["label_fr"],
        "area_hectares": float(area_hectares),
        "loan_amount_xaf": loan_val,
        "cereal_yield_mean_2020_2024_kg_ha": yield_mean_kg_ha,
        "estimated_production_kg": est_prod_kg,
        "dry_years_risk": dry_info,
        "market_credit_passport": cp_match,
        "scenarios": scenarios,
        "repayment_schedule": repayment_schedule,
        "sources": ["WFP", "FEWS NET", "NASA POWER Agro", "World Bank"],
        "licenses": ["CC BY-IGO 3.0", "Attribution Required", "Public Domain (NASA)", "CC BY 4.0"],
        "spatial_resolution": "province / regional_city_hub",
        "confidence_level": "Composite_Historical_ML_Satellite",
        "disclaimer": disclaimer,
    }


_MONTH_NAMES_FR = {
    1: "Janv.", 2: "Fév.", 3: "Mars", 4: "Avr.", 5: "Mai", 6: "Juin",
    7: "Juil.", 8: "Août", 9: "Sept.", 10: "Oct.", 11: "Nov.", 12: "Déc.",
}

_ENTREPRENEUR_PROFILES: dict[str, dict[str, Any]] = {
    "petit_commercant": {
        "label": "Petit commerçant / Débutant",
        "default_holding_months": 1,
        "advice": [
            "Rotation courte (1–2 mois) : évitez d'immobiliser tout votre capital dans du stockage long ; privilégiez l'achat-revente rapide.",
            "Conservez au moins 15 % de trésorerie de sécurité pour les imprévus de transport ou de manutention.",
            "Surveillez le prix au coro et au sac de 100 kg pour protéger votre marge nette au détail.",
        ],
    },
    "stockeur_saisonnier": {
        "label": "Stockeur / Collecteur saisonnier",
        "default_holding_months": 6,
        "advice": [
            "Stratégie temporelle : achetez uniquement lorsque le prix est dans le bas de son cycle historique (post-récolte) et visez la fenêtre de soudure.",
            "Anticipez le coût cumulé du magasinage et des pertes de conservation (charançons/humidité) sur toute la durée d'immobilisation.",
            "Fractionnez vos ventes par paliers (ex. 50 % au début de la hausse, 50 % au pic saisonnier) pour sécuriser le capital.",
        ],
    },
    "grossiste_arbitragiste": {
        "label": "Grossiste / Coopérative",
        "default_holding_months": 2,
        "advice": [
            "Optimisez par volume (tonnes / camions) entre zones excédentaires et pôles déficitaires.",
            "Vérifiez que l'écart brut entre provinces dépasse le coût réel du fret et des taxes routières avant affrètement.",
            "Diversifiez sur 2 cultures complémentaires (ex. une céréale + une légumineuse/oléagineux) pour lisser le risque.",
        ],
    },
    "investisseur": {
        "label": "Investisseur / Co-financeur",
        "default_holding_months": 6,
        "advice": [
            "Évaluez la rentabilité sur le scénario Prudent (Plancher) avant de vous fier au pic saisonnier.",
            "Formalisez la traçabilité du stock (magasin, qualité des sacs, calendrier de sortie) et exigez un seuil de point mort clair.",
            "Comparez le ROI annualisé sur 6 mois aux autres placements disponibles avant d'engager le capital.",
        ],
    },
}


def compute_campaign_investment_plan(
    *,
    hist_df: Any,
    forecast_df: Any,
    track_record: Optional[dict[str, Any]] = None,
    capital_xaf: float,
    origin_province: str,
    entrepreneur_status: str = "petit_commercant",
    crop_id: Optional[str] = None,
    holding_months: Optional[int] = None,
    coro_weight_kg: float = 2.5,
    bag_weight_kg: float = 100.0,
    transport_per_bag_xaf: float = 0.0,
    storage_per_bag_month_xaf: float = 0.0,
    bag_cost_xaf: float = 0.0,
    loss_pct: float = 0.0,
) -> dict[str, Any]:
    """Simulateur temporel tchadien : dimensionne capital, sacs/coros, timing historique et ROI selon le statut."""
    status_key = (entrepreneur_status or "petit_commercant").strip().lower()
    if status_key not in _ENTREPRENEUR_PROFILES:
        status_key = "petit_commercant"
    profile = _ENTREPRENEUR_PROFILES[status_key]
    months_hold = int(holding_months) if (holding_months and 1 <= int(holding_months) <= 12) else int(profile["default_holding_months"])
    coro_kg = max(0.5, float(coro_weight_kg or 2.5))
    bag_kg = max(10.0, float(bag_weight_kg or 100.0))
    cap = max(1.0, float(capital_xaf))
    loss_ratio = max(0.0, min(0.4, float(loss_pct or 0.0) / 100.0))

    candidates = [_normalize_crop_id(crop_id)] if (crop_id and crop_id.strip()) else list(SUPPORTED_AGRO_CROPS.keys())
    evaluated: list[dict[str, Any]] = []

    for cid in candidates:
        meta = SUPPORTED_AGRO_CROPS[cid]
        comm = meta["commodity_std"]

        # La provenance est suivie séparément pour l'historique et les prévisions.
        used_history_fallback = False
        used_forecast_fallback = False
        used_national_fallback = False

        # Données historiques province (ou repli sur une autre zone pour la denrée)
        h_scope = None
        if hist_df is not None and not getattr(hist_df, "empty", True):
            h_comm = hist_df[hist_df["commodity_std"] == comm]
            if not h_comm.empty:
                has_province = "province" in h_comm.columns
                h_prov = h_comm[h_comm["province"].astype(str).str.lower() == origin_province.strip().lower()] if has_province else h_comm.iloc[0:0]
                h_scope = h_prov if not h_prov.empty else h_comm
                used_history_fallback = bool(not has_province or h_prov.empty)

        f_scope = None
        if forecast_df is not None and not getattr(forecast_df, "empty", True):
            f_comm = forecast_df[forecast_df["commodity_std"] == comm]
            if not f_comm.empty:
                has_province = "province" in f_comm.columns
                f_prov = f_comm[f_comm["province"].astype(str).str.lower() == origin_province.strip().lower()] if has_province else f_comm.iloc[0:0]
                f_scope = f_prov if not f_prov.empty else f_comm
                used_forecast_fallback = bool(not has_province or f_prov.empty)

        buy_px: Optional[float] = None
        pred_t1: Optional[float] = None
        forecast_month: Optional[str] = None
        observed_month: Optional[str] = None
        cur_month: Optional[int] = None
        forecast_source_provinces: list[str] = []
        # Use one explicit, latest forecast period. Averaging forecasts from
        # different target months silently mixes incomparable horizons.
        if f_scope is not None and not f_scope.empty:
            forecast_rows = f_scope.copy()
            if "forecast_t1" in forecast_rows.columns:
                forecast_rows["forecast_t1"] = pd.to_numeric(forecast_rows["forecast_t1"], errors="coerce")
                forecast_rows = forecast_rows[forecast_rows["forecast_t1"] > 0]
            else:
                forecast_rows = forecast_rows.iloc[0:0]
            if "forecast_month" in forecast_rows.columns:
                valid_month = forecast_rows["forecast_month"].astype(str).str.match(r"^\d{4}-(0[1-9]|1[0-2])$")
                forecast_rows = forecast_rows[valid_month]
                if not forecast_rows.empty:
                    forecast_month = str(forecast_rows["forecast_month"].max())
                    forecast_rows = forecast_rows[forecast_rows["forecast_month"].astype(str) == forecast_month]
            if not forecast_rows.empty:
                pred_t1 = float(forecast_rows["forecast_t1"].mean())
                if "province" in forecast_rows.columns:
                    forecast_source_provinces = sorted({
                        str(value).strip()
                        for value in forecast_rows["province"].dropna().unique()
                        if str(value).strip()
                    })

            # Buy price comes from the latest observed month, never from an
            # average spanning old and recent observations.
            obs_col = "last_observed_price" if "last_observed_price" in f_scope.columns else ("value" if "value" in f_scope.columns else None)
            if obs_col:
                observed_rows = f_scope.copy()
                observed_rows[obs_col] = pd.to_numeric(observed_rows[obs_col], errors="coerce")
                observed_rows = observed_rows[observed_rows[obs_col] > 0]
                if "last_observed_month" in observed_rows.columns:
                    valid_obs = observed_rows["last_observed_month"].astype(str).str.match(r"^\d{4}-(0[1-9]|1[0-2])$")
                    observed_rows = observed_rows[valid_obs]
                    if not observed_rows.empty:
                        observed_month = str(observed_rows["last_observed_month"].max())
                        observed_rows = observed_rows[observed_rows["last_observed_month"].astype(str) == observed_month]
                if not observed_rows.empty:
                    buy_px = float(observed_rows[obs_col].mean())
                    if observed_month:
                        try:
                            cur_month = int(observed_month[5:7])
                        except (ValueError, IndexError):
                            observed_month = None

        history_observations = 0
        history_years: list[int] = []
        history_source_provinces: list[str] = []
        if h_scope is not None and not h_scope.empty and "province" in h_scope.columns:
            history_source_provinces = sorted({
                str(value).strip()
                for value in h_scope["province"].dropna().unique()
                if str(value).strip()
            })
        used_national_fallback = used_history_fallback or used_forecast_fallback
        if h_scope is not None and not h_scope.empty:
            history_observations = int(h_scope["value"].dropna().shape[0]) if "value" in h_scope.columns else 0
            if "year_month" in h_scope.columns:
                history_years = sorted({int(str(v)[:4]) for v in h_scope["year_month"].dropna().astype(str) if str(v)[:4].isdigit()})
        hist_vals = h_scope["value"].dropna().astype(float) if (h_scope is not None and not h_scope.empty and "value" in h_scope.columns) else None
        if (buy_px is None or buy_px <= 0) and hist_vals is not None and not hist_vals.empty:
            # Deterministic fallback: sort by observation month before selecting
            # the latest available historical price.
            if "year_month" in h_scope.columns:
                historical_rows = h_scope[["year_month", "value"]].copy()
                historical_rows["value"] = pd.to_numeric(historical_rows["value"], errors="coerce")
                historical_rows = historical_rows.dropna(subset=["year_month", "value"])
                historical_rows = historical_rows[historical_rows["value"] > 0]
                if not historical_rows.empty:
                    latest_history_month = str(historical_rows["year_month"].astype(str).max())
                    latest_rows = historical_rows[historical_rows["year_month"].astype(str) == latest_history_month]
                    buy_px = float(latest_rows["value"].mean())
                    observed_month = latest_history_month
                    cur_month = int(latest_history_month[5:7])
            else:
                buy_px = float(hist_vals.iloc[-1])

        if buy_px is None or buy_px <= 0:
            continue

        # Positionnement historique (percentile 2020-2026) & saisonnalité mensuelle
        percentile_pct = 50.0
        floor_px = buy_px * 0.85
        peak_px = buy_px * 1.25
        cheapest_months: list[str] = []
        peak_months: list[str] = []
        target_seasonal_px = pred_t1 or buy_px

        if hist_vals is not None and not hist_vals.empty:
            percentile_pct = round(float((hist_vals <= buy_px).mean() * 100.0), 1)
            recent_h = h_scope[h_scope["year_month"].astype(str) >= "2024-01"]["value"].dropna().astype(float) if "year_month" in h_scope.columns else hist_vals
            if recent_h.empty:
                recent_h = hist_vals
            floor_px = float(recent_h.quantile(0.15))
            peak_px = float(recent_h.quantile(0.90))

            if "year_month" in h_scope.columns:
                tmp = h_scope[["year_month", "value"]].dropna().copy()
                tmp["m"] = tmp["year_month"].astype(str).str.slice(5, 7)
                tmp = tmp[tmp["m"].str.isdigit()]
                if not tmp.empty:
                    tmp["m_int"] = tmp["m"].astype(int)
                    by_m = tmp.groupby("m_int")["value"].mean().sort_values()
                    cheapest_months = [_MONTH_NAMES_FR.get(int(m), str(m)) for m in by_m.head(2).index]
                    peak_months = [_MONTH_NAMES_FR.get(int(m), str(m)) for m in by_m.tail(2).index[::-1]]
                    target_m = (
                        ((cur_month - 1 + months_hold) % 12) + 1
                        if cur_month is not None else None
                    )
                    if months_hold > 1 and target_m is not None and target_m in by_m.index:
                        # Ajuste la référence saisonnière par le ratio historique entre le mois cible et le mois actuel
                        cur_m_avg = float(by_m.get(cur_month, buy_px))
                        tgt_m_avg = float(by_m.loc[target_m])
                        if cur_m_avg > 0:
                            target_seasonal_px = buy_px * (tgt_m_avg / cur_m_avg)

        if percentile_pct <= 30.0:
            timing_signal, timing_label = "fenetre_achat", "Fenêtre d'achat favorable (prix historiquement bas)"
        elif percentile_pct >= 70.0:
            timing_signal, timing_label = "pic_eleve", "Prix historiquement élevé (prudence sur le stockage)"
        else:
            timing_signal, timing_label = "neutre", "Zone de prix intermédiaire (marge dépendante des frais)"

        # Dimensionnement capital & coûts réels déclarés
        unit_buy_bag = (buy_px * bag_kg) + float(bag_cost_xaf or 0.0) + float(transport_per_bag_xaf or 0.0) + (float(storage_per_bag_month_xaf or 0.0) * months_hold)
        bags_count = int(cap // unit_buy_bag) if unit_buy_bag > 0 else 0
        if bags_count <= 0:
            bags_count = 0
        invested_xaf = round(bags_count * unit_buy_bag)
        reserve_xaf = round(max(0.0, cap - invested_xaf))
        gross_kg = bags_count * bag_kg
        sellable_kg = gross_kg * (1.0 - loss_ratio)
        coros_equiv = round(gross_kg / coro_kg, 1)
        breakeven_px = round(invested_xaf / sellable_kg, 1) if sellable_kg > 0 else round(buy_px, 1)

        central_px = (pred_t1 if (months_hold == 1 and pred_t1) else target_seasonal_px)
        # En horizon court (1 mois), central = ML t+1 ; sinon ratio saisonnier historique
        def _build_scen(sid: str, label: str, px: float) -> dict[str, Any]:
            rev = round(sellable_kg * px)
            profit = round(rev - invested_xaf)
            roi = round((profit / invested_xaf) * 100.0, 1) if invested_xaf > 0 else 0.0
            ann_roi = round(roi * (12.0 / months_hold), 1) if months_hold > 0 else roi
            return {
                "id": sid,
                "label": label,
                "sell_price_xaf_kg": round(px, 1),
                "sell_price_bag_100kg_xaf": round(px * bag_kg),
                "gross_revenue_xaf": rev,
                "net_profit_xaf": profit,
                "roi_pct": roi,
                "annualized_roi_pct": ann_roi,
            }

        scenarios = [
            _build_scen("prudent_floor", "Scénario Prudent (Plancher 2024–2026)", floor_px),
            _build_scen("central_horizon", f"Scénario Central (Horizon {months_hold} mois)", central_px),
            _build_scen("peak_soudure", "Scénario Pic Soudure historique", peak_px),
        ]
        central_roi = scenarios[1]["roi_pct"]
        # Une opportunité n'est recommandable que si le capital achète au moins un sac
        # et si le scénario central reste bénéficiaire après les coûts déclarés.
        recommendation_eligible = bool(bags_count > 0 and central_roi > 0 and sellable_kg > 0)
        # Le score classe les opportunités viables ; il ne transforme jamais un ROI négatif en opportunité.
        raw_score = (100.0 - percentile_pct) * 0.5 + max(-20.0, min(50.0, central_roi))
        opp_score = round(max(0.0, min(100.0, raw_score)) if recommendation_eligible else 0.0, 1)
        rec_tr = (track_record or {}).get(comm) or {}
        mape = rec_tr.get("mape_pct") if rec_tr.get("mape_pct") is not None else rec_tr.get("MAPE_pct")

        target_m_name = (
            _MONTH_NAMES_FR.get(((cur_month - 1 + months_hold) % 12) + 1, "")
            if cur_month is not None else ""
        )
        whatsapp_summary = (
            f"Plan Campagne FreeData.td ({profile['label']})\n"
            f"• Produit : {meta['label_fr']} | Ville : {origin_province}\n"
            f"• Capital : {round(cap):,} FCFA → {bags_count} sacs ({bag_kg:g} kg) ≈ {coros_equiv} coros\n"
            f"• Prix achat : {round(buy_px, 1)} F/kg ({round(buy_px * bag_kg):,} F/sac | {round(buy_px * coro_kg):,} F/coro)\n"
            f"• Signal marché : {timing_label} (percentile {percentile_pct}%)\n"
            f"• Point mort : {breakeven_px} F/kg | Horizon : {months_hold} mois ({target_m_name})\n"
            f"• Gain estimé (Central) : {scenarios[1]['net_profit_xaf']:+,} FCFA ({scenarios[1]['roi_pct']}%)"
        ).replace(",", " ")

        evaluated.append({
            "crop_id": cid,
            "commodity_std": comm,
            "label_fr": meta["label_fr"],
            "opportunity_score": opp_score,
            "recommendation_eligible": recommendation_eligible,
            "recommendation_status": "viable" if recommendation_eligible else ("capital_insufficient" if bags_count <= 0 else "negative_central_margin"),
            "data_scope": "province" if not used_national_fallback else "commodity_fallback",
            "used_national_fallback": used_national_fallback,
            "used_nonlocal_fallback": used_national_fallback,
            "history_data_scope": "province" if not used_history_fallback else "commodity_fallback",
            "forecast_data_scope": "province" if not used_forecast_fallback else "commodity_fallback",
            "history_observations": history_observations,
            "history_source_provinces": history_source_provinces,
            "forecast_source_provinces": forecast_source_provinces,
            "forecast_observations": int(len(forecast_rows)) if f_scope is not None and not f_scope.empty else 0,
            "history_years": history_years,
            "history_year_count": len(history_years),
            "last_observed_month": observed_month,
            "forecast_month": forecast_month,
            "forecast_rows_used": int(len(forecast_rows)) if f_scope is not None and not f_scope.empty else 0,
            "buy_price_xaf_kg": round(buy_px, 1),
            "buy_price_bag_100kg_xaf": round(buy_px * bag_kg),
            "buy_price_coro_xaf": round(buy_px * coro_kg),
            "percentile_rank_pct": percentile_pct,
            "timing_signal": timing_signal,
            "timing_label": timing_label,
            "bags_count": bags_count,
            "bag_weight_kg": bag_kg,
            "coros_equiv": coros_equiv,
            "coro_weight_kg": coro_kg,
            "invested_xaf": invested_xaf,
            "cash_reserve_xaf": reserve_xaf,
            "breakeven_price_xaf_kg": breakeven_px,
            "holding_months": months_hold,
            "target_exit_month": target_m_name,
            "cheapest_months": cheapest_months,
            "peak_months": peak_months,
            "historical_mape_pct": round(float(mape), 2) if isinstance(mape, (int, float)) else None,
            "scenarios": scenarios,
            "whatsapp_summary": whatsapp_summary,
        })

    evaluated.sort(key=lambda x: (x["recommendation_eligible"], x["opportunity_score"]), reverse=True)
    best = next((item for item in evaluated if item["recommendation_eligible"]), None)
    return {
        "entrepreneur_status": status_key,
        "entrepreneur_label": profile["label"],
        "origin_province": origin_province,
        "capital_xaf": round(cap),
        "holding_months": months_hold,
        "strategic_advice": profile["advice"],
        "recommended_plan": best,
        "recommendation_status": "viable_opportunity" if best else "no_viable_opportunity",
        "recommendation_message": ("Au moins une stratégie présente une marge centrale positive selon les hypothèses saisies." if best else "Aucune opportunité ne satisfait actuellement les critères minimaux : capital permettant d'acheter au moins un sac et marge centrale positive après coûts déclarés. Modifiez les hypothèses ou attendez de nouvelles données."),
        "all_opportunities": evaluated,
        "sources": ["WFP", "FEWS NET"],
        "license": "CC BY-IGO 3.0 / Attribution Required (FreeData.td)",
    }


def compute_farm_operating_account(
    *,
    province: str,
    crop_id: str,
    area_hectares: float,
    hist_df: Any,
    forecast_df: Any,
    track_record: Optional[dict[str, Any]] = None,
    national_agro_rows: Optional[list[dict[str, Any]]] = None,
    target_yield_kg_ha: Optional[float] = None,
    farmgate_discount_pct: float = 8.0,
    seed_cost_per_ha_xaf: float = 0.0,
    fertilizer_cost_per_ha_xaf: float = 0.0,
    labor_cost_per_ha_xaf: float = 0.0,
    land_prep_irrigation_per_ha_xaf: float = 0.0,
    harvest_postharvest_per_ha_xaf: float = 0.0,
    other_opex_per_ha_xaf: float = 0.0,
    capex_total_xaf: float = 0.0,
    loan_amount_xaf: float = 0.0,
    interest_rate_pct: float = 0.0,
) -> dict[str, Any]:
    """Compte d'exploitation agricole (OPEX/CAPEX saisis + prix WFP/FEWS NET vérifiés)."""
    from src.agro_indicators import HUB_PROVINCE, canonical_region, national_indicator_key

    cid = _normalize_crop_id(crop_id)
    meta = SUPPORTED_AGRO_CROPS[cid]
    comm = meta["commodity_std"]

    hub = canonical_region(province)
    prov_name = HUB_PROVINCE.get(hub, province) if (hub and hub != "national") else province.strip()
    # Validation stricte : une entrée invalide est refusée, jamais corrigée en silence.
    numeric_inputs = (
        area_hectares, farmgate_discount_pct, seed_cost_per_ha_xaf,
        fertilizer_cost_per_ha_xaf, labor_cost_per_ha_xaf,
        land_prep_irrigation_per_ha_xaf, harvest_postharvest_per_ha_xaf,
        other_opex_per_ha_xaf, capex_total_xaf, loan_amount_xaf, interest_rate_pct,
    )
    if any(not math.isfinite(float(value)) for value in numeric_inputs):
        raise ValueError("Tous les paramètres financiers doivent être des nombres finis.")
    if not 0 < float(area_hectares) <= 500_000:
        raise ValueError("La superficie doit être comprise entre 0 et 500 000 hectares.")
    if not 0 <= float(farmgate_discount_pct) <= 50:
        raise ValueError("La décote bord-champ doit être comprise entre 0 et 50 %.")
    if any(float(value) < 0 for value in numeric_inputs[2:]):
        raise ValueError("Les coûts et financements doivent être positifs ou nuls.")
    if float(interest_rate_pct) > 100:
        raise ValueError("Le taux d’intérêt doit être compris entre 0 et 100 %.")
    if target_yield_kg_ha is not None and (
        not math.isfinite(float(target_yield_kg_ha)) or not 0 < float(target_yield_kg_ha) <= 50_000
    ):
        raise ValueError("Le rendement cible doit être compris entre 0 et 50 000 kg/ha.")

    area = float(area_hectares)
    disc_ratio = float(farmgate_discount_pct) / 100.0

    # Rendement : saisi par l'opérateur, proxy national indicatif ou valeur technique de repli.
    yield_is_proxy = not (target_yield_kg_ha is not None and target_yield_kg_ha > 0)
    if not yield_is_proxy:
        y_ha = float(target_yield_kg_ha)
        y_source = "Rendement cible saisi par l'opérateur / agronome"
        yield_source_type = "user_input"
    else:
        wb_vals = []
        for r in (national_agro_rows or []):
            try:
                year = int(str(r.get("reference_date", "0"))[:4] or 0)
                value = float(r.get("value"))
            except (TypeError, ValueError):
                continue
            if (
                national_indicator_key(r.get("indicator", "")) == "cereal_yield"
                and 2020 <= year <= 2024
                and math.isfinite(value)
                and value > 0
            ):
                wb_vals.append(value)
        if wb_vals:
            y_ha = round(sum(wb_vals) / len(wb_vals), 1)
            y_source = f"Proxy céréalier national World Bank 2020–2024 ({y_ha:.1f} kg/ha), non spécifique à la parcelle"
            yield_source_type = "world_bank_national_proxy"
        else:
            y_ha = 834.6
            y_source = "Valeur technique de repli (834,6 kg/ha), non observée et non vérifiée"
            yield_source_type = "technical_fallback"

    production_kg = round(area * y_ha, 1)

    # OPEX & CAPEX
    opex_items = {
        "Semences": max(0.0, float(seed_cost_per_ha_xaf)),
        "Engrais & intrants": max(0.0, float(fertilizer_cost_per_ha_xaf)),
        "Main-d'œuvre": max(0.0, float(labor_cost_per_ha_xaf)),
        "Préparation sol & irrigation": max(0.0, float(land_prep_irrigation_per_ha_xaf)),
        "Récolte & sacs": max(0.0, float(harvest_postharvest_per_ha_xaf)),
        "Autres frais": max(0.0, float(other_opex_per_ha_xaf)),
    }
    opex_per_ha = round(sum(opex_items.values()), 1)
    opex_total = round(opex_per_ha * area)
    capex_total = round(max(0.0, float(capex_total_xaf)))
    total_investment = opex_total + capex_total

    loan_val = max(0.0, float(loan_amount_xaf))
    rate_val = max(0.0, float(interest_rate_pct))
    # A DSCR fiable exige une durée et un échéancier de remboursement, absents des entrées actuelles.
    debt_service = None

    # Prix vérifiés (WFP/FEWS NET + ML t+1), avec provenance géographique explicite.
    stress_px: Optional[float] = None
    central_px: Optional[float] = None
    storage_px: Optional[float] = None
    history_data_scope = "unavailable"
    forecast_data_scope = "unavailable"
    history_used_nonlocal_fallback = False
    forecast_used_nonlocal_fallback = False
    history_source_provinces: list[str] = []
    forecast_source_provinces: list[str] = []
    history_observations = 0
    forecast_observations = 0

    if hist_df is not None and not getattr(hist_df, "empty", True):
        h_comm = hist_df[hist_df["commodity_std"] == comm]
        if "province" in h_comm.columns:
            h_prov = h_comm[
                h_comm["province"].astype(str).str.strip().str.lower()
                == prov_name.lower()
            ]
            local_history_available = (
                "value" in h_prov.columns and not h_prov["value"].dropna().empty
            )
            commodity_history_available = (
                "value" in h_comm.columns and not h_comm["value"].dropna().empty
            )
            h_scope = (
                h_prov
                if local_history_available
                else h_comm if commodity_history_available else h_prov
            )
            history_used_nonlocal_fallback = (
                not local_history_available and commodity_history_available
            )
            history_data_scope = (
                "province"
                if local_history_available
                else "commodity_fallback"
                if commodity_history_available
                else "unavailable"
            )
        else:
            h_scope = h_comm
            history_used_nonlocal_fallback = (
                "value" in h_scope.columns and not h_scope["value"].dropna().empty
            )
            history_data_scope = (
                "unknown_scope" if history_used_nonlocal_fallback else "unavailable"
            )

        if not h_scope.empty and "province" in h_scope.columns:
            history_source_provinces = sorted(
                {
                    str(value).strip()
                    for value in h_scope["province"].dropna().unique()
                    if str(value).strip()
                }
            )
        if not h_scope.empty and "value" in h_scope.columns:
            history_values = h_scope["value"].dropna()
            history_observations = int(len(history_values))
            if not history_values.empty:
                storage_px = round(float(history_values.median()), 1)
                if "year_month" in h_scope.columns:
                    recent = h_scope[h_scope["year_month"].astype(str) >= "2024-01"]
                    recent_values = recent["value"].dropna()
                    if not recent_values.empty:
                        stress_px = round(float(recent_values.min()), 1)
                if stress_px is None:
                    stress_px = round(float(history_values.min()), 1)

    if forecast_df is not None and not getattr(forecast_df, "empty", True):
        f_comm = forecast_df[forecast_df["commodity_std"] == comm]
        if "province" in f_comm.columns:
            f_prov = f_comm[
                f_comm["province"].astype(str).str.strip().str.lower()
                == prov_name.lower()
            ]
            local_forecast_available = (
                "forecast_t1" in f_prov.columns
                and not f_prov["forecast_t1"].dropna().empty
            )
            commodity_forecast_available = (
                "forecast_t1" in f_comm.columns
                and not f_comm["forecast_t1"].dropna().empty
            )
            f_scope = (
                f_prov
                if local_forecast_available
                else f_comm if commodity_forecast_available else f_prov
            )
            forecast_used_nonlocal_fallback = (
                not local_forecast_available and commodity_forecast_available
            )
            forecast_data_scope = (
                "province"
                if local_forecast_available
                else "commodity_fallback"
                if commodity_forecast_available
                else "unavailable"
            )
        else:
            f_scope = f_comm
            forecast_used_nonlocal_fallback = (
                "forecast_t1" in f_scope.columns
                and not f_scope["forecast_t1"].dropna().empty
            )
            forecast_data_scope = (
                "unknown_scope" if forecast_used_nonlocal_fallback else "unavailable"
            )

        if not f_scope.empty and "province" in f_scope.columns:
            forecast_source_provinces = sorted(
                {
                    str(value).strip()
                    for value in f_scope["province"].dropna().unique()
                    if str(value).strip()
                }
            )
        if not f_scope.empty and "forecast_t1" in f_scope.columns:
            forecast_values = f_scope["forecast_t1"].dropna()
            forecast_observations = int(len(forecast_values))
            if not forecast_values.empty:
                central_px = round(float(forecast_values.mean()), 1)

    used_nonlocal_fallback = (
        history_used_nonlocal_fallback or forecast_used_nonlocal_fallback
    )
    stress_data_scope = history_data_scope
    stress_source_provinces = list(history_source_provinces)
    stress_observations = history_observations

    if central_px is not None and stress_px is not None and central_px < stress_px:
        stress_px = central_px
        stress_data_scope = forecast_data_scope
        stress_source_provinces = list(forecast_source_provinces)
        stress_observations = forecast_observations

    def _build_pnl(
        sid: str,
        label: str,
        mkt_px: Optional[float],
        data_scope: str,
        source_provinces: list[str],
        source_observations: int,
    ) -> dict[str, Any]:
        if mkt_px is None or mkt_px <= 0:
            return {
                "id": sid,
                "label": label,
                "market_price_xaf_kg": None,
                "farmgate_price_xaf_kg": None,
                "gross_revenue_xaf": None,
                "ebitda_margin_xaf": None,
                "net_profit_after_capex_xaf": None,
                "roi_on_opex_pct": None,
                "roi_on_total_pct": None,
                "dscr": None,
                "data_scope": data_scope,
                "source_provinces": source_provinces,
                "source_observations": source_observations,
            }
        fg_px = round(mkt_px * (1.0 - disc_ratio), 1)
        ca = round(production_kg * fg_px)
        ebitda = round(ca - opex_total)
        net_after_capex = round(ca - total_investment)
        roi_opex = round((ebitda / opex_total) * 100.0, 1) if opex_total > 0 else None
        roi_total = round((net_after_capex / total_investment) * 100.0, 1) if total_investment > 0 else None
        dscr = None
        return {
            "id": sid,
            "label": label,
            "market_price_xaf_kg": round(mkt_px, 1),
            "farmgate_price_xaf_kg": fg_px,
            "gross_revenue_xaf": ca,
            "ebitda_margin_xaf": ebitda,
            "net_profit_after_capex_xaf": net_after_capex,
            "roi_on_opex_pct": roi_opex,
            "roi_on_total_pct": roi_total,
            "dscr": dscr,
            "data_scope": data_scope,
            "source_provinces": source_provinces,
            "source_observations": source_observations,
        }

    scenarios = [
        _build_pnl(
            "stress_floor",
            "Scénario prudent (prix bas historique ou ML)",
            stress_px,
            stress_data_scope,
            stress_source_provinces,
            stress_observations,
        ),
        _build_pnl(
            "central_ml",
            "Scénario Central (Prévision ML t+1)",
            central_px,
            forecast_data_scope,
            forecast_source_provinces,
            forecast_observations,
        ),
        _build_pnl(
            "storage_median",
            "Médiane Historique (Stockage)",
            storage_px,
            history_data_scope,
            history_source_provinces,
            history_observations,
        ),
    ]

    be_opex_px = round(opex_total / production_kg, 1) if production_kg > 0 else None
    be_total_px = round(total_investment / production_kg, 1) if production_kg > 0 else None
    central_fg = scenarios[1].get("farmgate_price_xaf_kg")
    be_yield_ha = round((opex_per_ha / central_fg), 1) if (central_fg and central_fg > 0 and opex_per_ha > 0) else None

    rec_tr = (track_record or {}).get(comm) or {}
    mape = rec_tr.get("mape_pct") if rec_tr.get("mape_pct") is not None else rec_tr.get("MAPE_pct")

    notes: list[str] = []
    if history_data_scope == "commodity_fallback":
        source_label = ", ".join(history_source_provinces) or "périmètre non précisé"
        notes.append(
            f"Prix historiques de {meta['label_fr']} indisponibles dans {prov_name} : "
            f"repli sur {source_label}. Ne pas interpréter ces prix comme des prix locaux."
        )
    elif history_data_scope == "unknown_scope":
        notes.append(
            "Le périmètre géographique des prix historiques n'est pas identifié ; "
            "ne pas les interpréter comme des prix locaux."
        )
    elif history_data_scope == "unavailable":
        notes.append(
            f"Aucun prix historique exploitable pour {meta['label_fr']} dans le périmètre analysé."
        )
    if forecast_data_scope == "commodity_fallback":
        source_label = ", ".join(forecast_source_provinces) or "périmètre non précisé"
        notes.append(
            f"Prévision ML de {meta['label_fr']} indisponible dans {prov_name} : "
            f"repli sur {source_label}. Ne pas interpréter cette prévision comme locale."
        )
    elif forecast_data_scope == "unknown_scope":
        notes.append(
            "Le périmètre géographique de la prévision ML n'est pas identifié."
        )
    elif forecast_data_scope == "unavailable":
        notes.append(
            f"Aucune prévision ML exploitable pour {meta['label_fr']} dans le périmètre analysé."
        )
    if opex_total <= 0:
        notes.append("Aucune charge OPEX n'a été renseignée : l'EBITDA et le résultat net ne représentent pas une rentabilité opérationnelle fiable. Renseignez les coûts réels avant toute décision.")
    if loan_val > 0:
        notes.append("DSCR non calculé : la durée, la fréquence et l'échéancier de remboursement du prêt ne sont pas renseignés. Le montant et le taux seuls ne suffisent pas.")
    if yield_source_type == "technical_fallback":
        notes.append(f"Aucun rendement saisi ni proxy national disponible : valeur technique de repli ({y_ha:.1f} kg/ha), non observée. Saisissez un rendement parcellaire cible avant toute décision.")
    elif yield_is_proxy:
        notes.append(f"Rendement basé sur le proxy céréalier national World Bank ({y_ha:.1f} kg/ha), non spécifique à la parcelle : saisir un rendement parcellaire cible pour un dossier investisseur.")
    if isinstance(mape, (int, float)):
        notes.append(f"Incertitude prix ML hors-temps : ±{round(float(mape), 1)}% MAPE historique sur {meta['label_fr']}.")

    return {
        "province": prov_name,
        "crop_id": cid,
        "commodity_std": comm,
        "label_fr": meta["label_fr"],
        "area_hectares": round(area, 2),
        "yield_kg_ha": round(y_ha, 1),
        "yield_source": y_source,
        "yield_is_proxy": yield_is_proxy,
        "yield_source_type": yield_source_type,
        "production_kg": production_kg,
        "farmgate_discount_pct": round(float(farmgate_discount_pct), 1),
        "opex_per_ha_xaf": opex_per_ha,
        "opex_total_xaf": opex_total,
        "opex_breakdown": [
            {"category": k, "per_ha_xaf": round(v), "total_xaf": round(v * area)}
            for k, v in opex_items.items()
            if v > 0
        ],
        "capex_total_xaf": capex_total,
        "total_investment_xaf": total_investment,
        "loan_amount_xaf": round(loan_val),
        "debt_service_xaf": debt_service,
        "debt_service_status": "unavailable_missing_repayment_schedule" if loan_val > 0 else "not_applicable",
        "interest_rate_pct": round(rate_val, 2),
        "breakeven_price_opex_xaf_kg": be_opex_px,
        "breakeven_price_total_xaf_kg": be_total_px,
        "breakeven_yield_kg_ha": be_yield_ha,
        "scenarios": scenarios,
        "history_data_scope": history_data_scope,
        "forecast_data_scope": forecast_data_scope,
        "used_nonlocal_fallback": used_nonlocal_fallback,
        "history_source_provinces": history_source_provinces,
        "forecast_source_provinces": forecast_source_provinces,
        "history_observations": history_observations,
        "forecast_observations": forecast_observations,
        "investor_readiness_notes": notes,
        "sources": ["WFP", "FEWS NET", "World Bank"],
        "license": "CC BY-IGO 3.0 / CC BY 4.0 / Attribution Required (FreeData.td)",
    }

