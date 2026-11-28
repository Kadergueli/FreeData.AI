"""Audit read-only de la couverture des intervalles de prévision sur des origines temporelles.

Ce script ne publie aucune prévision et n'écrit rien dans Supabase.
Il lit les prix avec le backend configuré, exécute le modèle existant sur plusieurs origines
historiques, puis mesure la couverture observée des intervalles annoncés à 80 %.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from src.config import settings
from src.backtest import run_backtest
from src.data_loader import load_clean_markets
from src.forecasting import run_forecasting_pipeline


def _coverage_rows(df: pd.DataFrame, group_col: str, min_n: int) -> list[dict]:
    rows = []
    for key, group in df.groupby(group_col, dropna=False):
        n = int(group["in_ci"].notna().sum())
        coverage = float(group["in_ci"].mean()) if n else None
        if n < min_n:
            status = "insufficient_sample"
        elif 0.75 <= coverage <= 0.85:
            status = "within_diagnostic_band"
        else:
            status = "outside_diagnostic_band"
        rows.append({
            group_col: str(key),
            "n": n,
            "coverage_pct": round(coverage * 100.0, 2) if coverage is not None else None,
            "status": status,
        })
    return sorted(rows, key=lambda item: (item["n"], item[group_col]), reverse=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origins", type=int, default=6, help="Nombre d'origines mensuelles (défaut: 6).")
    parser.add_argument("--min-history", type=int, default=12, help="Historique minimum par série (défaut: 12).")
    parser.add_argument("--min-group-sample", type=int, default=20, help="Seuil d'affichage par groupe (défaut: 20).")
    args = parser.parse_args()
    if args.origins < 2 or args.min_history < 3 or args.min_group_sample < 1:
        parser.error("origins >= 2, min-history >= 3 et min-group-sample >= 1 sont requis.")

    prices = load_clean_markets()
    results = run_backtest(
        prices,
        n_origins=args.origins,
        min_history=args.min_history,
        model_fn=run_forecasting_pipeline,
    )
    model = results[results["method"] == "model"].copy() if not results.empty else pd.DataFrame()
    if model.empty:
        payload = {"status": "insufficient_data", "message": "Aucune prévision t+1 évaluable."}
        print(json.dumps(payload, ensure_ascii=False))
        return 2

    overall = float(model["in_ci"].mean())
    quality = []
    for (forecast_quality, interval_status), group in model.groupby(
        ["forecast_quality", "interval_status"], dropna=False
    ):
        quality.append({
            "forecast_quality": str(forecast_quality),
            "interval_status": str(interval_status),
            "n": int(len(group)),
            "coverage_pct": round(float(group["in_ci"].mean()) * 100.0, 2),
        })

    report = {
        "status": "completed",
        "backend": settings.data_backend,
        "origins": args.origins,
        "min_history": args.min_history,
        "evaluated_forecasts": int(len(model)),
        "overall_80_interval_coverage_pct": round(overall * 100.0, 2),
        "diagnostic_band_pct": [75.0, 85.0],
        "interpretation": (
            "Bande indicative de diagnostic, pas une preuve de garantie statistique. "
            "Examiner la couverture par produit, province et qualité avant toute publication."
        ),
        "by_forecast_quality": quality,
        "by_commodity": _coverage_rows(model, "commodity_std", args.min_group_sample),
        "by_province": _coverage_rows(model, "province", args.min_group_sample),
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
