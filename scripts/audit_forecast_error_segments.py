"""Diagnostic read-only des erreurs de prévision t+1 par produit, lieu, période et choc.

Le script n'entraîne ni ne publie aucun modèle. Il utilise le backtest rolling-origin
et compare les mêmes séries/mois pour FreeData, MA3 et le naïf.
"""
from __future__ import annotations

import argparse
import json
import sys
from dataclasses import replace
from pathlib import Path
from unittest.mock import patch

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import src.data_loader as data_loader
from src.backtest import run_backtest
from src.config import settings
from src.seasonality import SERIES_KEYS


def load_prices() -> pd.DataFrame:
    # Lecture locale temporaire avec service_role si la clé anon ne peut pas lire la vue.
    # Ne modifie ni les variables d'environnement, ni la configuration globale, ni Supabase.
    if settings.data_backend == "supabase_rest" and settings.supabase_service_key:
        read_settings = replace(data_loader.settings, supabase_key="")
        with patch.object(data_loader, "settings", read_settings):
            return data_loader.load_clean_markets()
    return data_loader.load_clean_markets()


def summarize_groups(df: pd.DataFrame, columns: list[str], min_n: int, limit: int = 20) -> list[dict]:
    rows = []
    for key, group in df.groupby(columns, dropna=False):
        if len(group) < min_n:
            continue
        if not isinstance(key, tuple):
            key = (key,)
        rows.append({
            **{col: str(val) for col, val in zip(columns, key)},
            "n": int(len(group)),
            "mae": round(float(group["abs_err_model"].mean()), 3),
            "mae_ma3": round(float(group["abs_err_ma3"].mean()), 3),
            "mae_naive": round(float(group["abs_err_naive"].mean()), 3),
            "gain_vs_current_ma3": round(float((group["abs_err_ma3"] - group["abs_err_model"]).mean()), 3),
            "gain_vs_naive": round(float((group["abs_err_naive"] - group["abs_err_model"]).mean()), 3),
            "bias": round(float(group["signed_err"].mean()), 3),
            "mape_pct": round(float(group["pct_err_model"].mean()), 2),
            "direction_accuracy_pct": round(float(group["direction_ok"].mean() * 100), 2),
            "coverage_ic80_pct": round(float(group["in_ci"].mean() * 100), 2),
        })
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origins", type=int, default=6)
    parser.add_argument("--min-history", type=int, default=12)
    parser.add_argument("--min-group-sample", type=int, default=30)
    parser.add_argument("--market-min-sample", type=int, default=4)
    args = parser.parse_args()
    if args.origins < 3 or args.min_history < 3 or args.min_group_sample < 1 or args.market_min_sample < 2:
        parser.error("Paramètres invalides.")

    prices = load_prices()
    if prices.empty:
        print(json.dumps({"status": "insufficient_data"}))
        return 2
    raw = run_backtest(prices, n_origins=args.origins, min_history=args.min_history)
    if raw.empty:
        print(json.dumps({"status": "insufficient_backtest_data"}))
        return 2

    methods = raw[raw["method"].isin(["model", "ma3", "naive"])].copy()
    keys = SERIES_KEYS + ["origin"]
    wide = methods.pivot_table(
        index=keys, columns="method",
        values=["forecast", "abs_err", "pct_err", "direction_ok", "in_ci", "actual", "last"],
        aggfunc="first",
    )
    wide.columns = [f"{a}_{b}" for a, b in wide.columns]
    wide = wide.reset_index()
    required = ["forecast_model", "abs_err_model", "abs_err_ma3", "abs_err_naive",
                "actual_model", "last_model", "in_ci_model", "direction_ok_model"]
    wide = wide.dropna(subset=required).copy()
    if wide.empty:
        print(json.dumps({"status": "no_common_model_comparisons"}))
        return 2

    wide["signed_err"] = wide["forecast_model"] - wide["actual_model"]
    wide["pct_err_model"] = wide["pct_err_model"]
    wide["in_ci"] = wide["in_ci_model"].astype(bool)
    wide["direction_ok"] = wide["direction_ok_model"].astype(bool)
    wide["actual_move_pct"] = (wide["actual_model"] / wide["last_model"] - 1.0) * 100.0
    wide["abs_move_pct"] = wide["actual_move_pct"].abs()
    wide["move_regime"] = pd.cut(
        wide["abs_move_pct"], bins=[-np.inf, 5, 10, 20, np.inf],
        labels=["0-5%", "5-10%", "10-20%", ">20%"], right=False,
    ).astype(str)
    wide["move_direction"] = np.select(
        [wide["actual_move_pct"] > 1, wide["actual_move_pct"] < -1],
        ["hausse", "baisse"], default="stable",
    )
    wide["error_sign"] = np.select(
        [wide["signed_err"] > 0, wide["signed_err"] < 0],
        ["surestimation", "sous-estimation"], default="exact",
    )

    worst_products = summarize_groups(wide, ["commodity_std"], args.min_group_sample)
    worst_products.sort(key=lambda x: x["gain_vs_current_ma3"])
    worst_provinces = summarize_groups(wide, ["province"], args.min_group_sample)
    worst_provinces.sort(key=lambda x: x["gain_vs_current_ma3"])
    by_origin = summarize_groups(wide, ["origin"], 1)
    by_origin.sort(key=lambda x: x["origin"])
    by_source = summarize_groups(wide, ["source"], args.min_group_sample)
    by_source.sort(key=lambda x: x["gain_vs_current_ma3"])
    by_move = summarize_groups(wide, ["move_regime", "move_direction"], args.min_group_sample)
    by_move.sort(key=lambda x: x["gain_vs_current_ma3"])
    product_origin = summarize_groups(wide, ["commodity_std", "origin"], args.min_group_sample)
    product_origin.sort(key=lambda x: x["gain_vs_current_ma3"])
    province_origin = summarize_groups(wide, ["province", "origin"], args.min_group_sample)
    province_origin.sort(key=lambda x: x["gain_vs_current_ma3"])
    market_groups = summarize_groups(
        wide, ["source", "province", "market_name", "commodity_std"], args.market_min_sample
    )
    market_groups.sort(key=lambda x: x["gain_vs_current_ma3"])

    # A market series is "best" only if it beats BOTH reference baselines.
    # Keep the unfiltered ranked list for transparency; do not label a series
    # best merely because it beats MA3 while losing to the naive baseline.
    eligible_best_market_groups = [
        row for row in market_groups
        if row["gain_vs_current_ma3"] > 0 and row["gain_vs_naive"] > 0
    ]
    eligible_best_market_groups.sort(
        key=lambda x: (x["gain_vs_current_ma3"], x["gain_vs_naive"]),
        reverse=True,
    )

    model_abs = wide["abs_err_model"]
    overall = {
        "n": int(len(wide)),
        "mae": round(float(model_abs.mean()), 3),
        "mae_ma3": round(float(wide["abs_err_ma3"].mean()), 3),
        "mae_naive": round(float(wide["abs_err_naive"].mean()), 3),
        "gain_vs_ma3": round(float((wide["abs_err_ma3"] - model_abs).mean()), 3),
        "gain_vs_naive": round(float((wide["abs_err_naive"] - model_abs).mean()), 3),
        "bias": round(float(wide["signed_err"].mean()), 3),
        "median_abs_error": round(float(model_abs.median()), 3),
        "p90_abs_error": round(float(model_abs.quantile(0.90)), 3),
        "mape_pct": round(float(wide["pct_err_model"].mean()), 2),
        "direction_accuracy_pct": round(float(wide["direction_ok"].mean() * 100), 2),
        "coverage_ic80_pct": round(float(wide["in_ci"].mean() * 100), 2),
        "overestimation_pct": round(float((wide["error_sign"] == "surestimation").mean() * 100), 2),
        "underestimation_pct": round(float((wide["error_sign"] == "sous-estimation").mean() * 100), 2),
    }

    report = {
        "status": "completed",
        "backend": settings.data_backend,
        "input_rows": int(len(prices)),
        "origins_evaluated": sorted(wide["origin"].unique().tolist()),
        "overall": overall,
        "by_origin": by_origin,
        "by_source": by_source,
        "by_commodity": worst_products,
        "by_province": worst_provinces,
        "by_price_move_regime": by_move,
        "worst_product_origin_groups": product_origin[:20],
        "worst_province_origin_groups": province_origin[:20],
        "worst_market_series": market_groups[:25],
        "best_market_series_beats_ma3_and_naive": eligible_best_market_groups[:15],
        "market_series_ranked_by_gain_vs_ma3": market_groups[-15:][::-1],
        "interpretation": {
            "gain_vs_current_ma3_positive": "FreeData a une MAE plus faible que MA3.",
            "gain_vs_naive_positive": "FreeData a une MAE plus faible que le prix naïf du dernier mois.",
            "bias_positive": "surestimation moyenne (prévision supérieure au prix observé).",
            "coverage_ic80_target": "environ 80%; lire avec les tailles d'échantillon.",
            "move_regime": "ampleur du mouvement réel entre le dernier prix connu et le prix cible.",
        },
        "safety": "Audit read-only : aucune écriture, aucun entraînement ou déploiement.",
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
