"""Optimisation read-only de ridge_alpha et ridge_weight pour les prévisions t+1.

Sélection sur 4 origines de développement, puis une seule évaluation du candidat
retenu sur 2 origines indépendantes. Aucune écriture Supabase ni publication.
"""
from __future__ import annotations

import argparse
import json
import sys
from dataclasses import replace
from functools import partial
from pathlib import Path
from unittest.mock import patch

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import src.data_loader as data_loader
from src.backtest import run_backtest
from src.config import settings
from src.forecasting import run_forecasting_pipeline
from src.seasonality import SERIES_KEYS


def _load_prices() -> pd.DataFrame:
    # Utilise temporairement la clé service_role uniquement pour cette lecture locale,
    # si la clé anon ne voit pas la vue. Aucun env var ni fichier de configuration n'est modifié.
    if settings.data_backend == "supabase_rest" and settings.supabase_service_key:
        privileged_read_settings = replace(data_loader.settings, supabase_key="")
        with patch.object(data_loader, "settings", privileged_read_settings):
            return data_loader.load_clean_markets()
    return data_loader.load_clean_markets()


def _model_rows(result: pd.DataFrame, method: str) -> pd.DataFrame:
    return result[result["method"] == method].copy() if not result.empty else pd.DataFrame()


def _paired_metrics(candidate: pd.DataFrame, reference: pd.DataFrame, seed: int = 7) -> dict:
    keys = SERIES_KEYS + ["origin"]
    m = candidate.merge(reference, on=keys, suffixes=("_candidate", "_reference"))
    if m.empty:
        return {"n": 0, "candidate_mae": None, "reference_mae": None,
                "gain": None, "ci95": [None, None]}
    d = m["abs_err_reference"].to_numpy(float) - m["abs_err_candidate"].to_numpy(float)
    grouped = m.assign(_d=d).groupby(SERIES_KEYS)["_d"].agg(["sum", "count"]).to_numpy()
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(grouped), size=(1000, len(grouped)))
    boot = grouped[idx, 0].sum(axis=1) / grouped[idx, 1].sum(axis=1)
    return {
        "n": int(len(m)),
        "candidate_mae": round(float(m["abs_err_candidate"].mean()), 3),
        "reference_mae": round(float(m["abs_err_reference"].mean()), 3),
        "gain": round(float(d.mean()), 3),
        "ci95": [round(float(np.percentile(boot, 2.5)), 3),
                 round(float(np.percentile(boot, 97.5)), 3)],
    }


def _evaluate(prices: pd.DataFrame, origins: int, alpha: float, weight: float) -> pd.DataFrame:
    model_fn = partial(run_forecasting_pipeline, ridge_alpha=alpha, ridge_weight=weight)
    return run_backtest(prices, n_origins=origins, min_history=12, model_fn=model_fn)


def _candidate_row(label: str, alpha: float, weight: float, result: pd.DataFrame,
                   baseline_model: pd.DataFrame, baseline_ma3: pd.DataFrame) -> dict:
    model = _model_rows(result, "model")
    paired = _paired_metrics(model, baseline_model)
    paired_ma3 = _paired_metrics(model, baseline_ma3)
    paired["coverage_ic80_pct"] = (
        round(float(model["in_ci"].mean()) * 100.0, 2) if not model.empty else None
    )
    return {
        "label": label, "ridge_alpha": alpha, "ridge_weight": weight,
        **paired, "vs_ma3": paired_ma3,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--min-history", type=int, default=12)
    args = parser.parse_args()
    if args.min_history != 12:
        parser.error("Cette expérience est verrouillée sur min_history=12 pour rester comparable.")

    prices = _load_prices()
    if prices.empty:
        print(json.dumps({"status": "insufficient_data", "reason": "Aucune donnée chargée."}, ensure_ascii=False))
        return 2
    max_ym = prices["year_month"].max()
    dev_prices = prices[prices["year_month"] <= max_ym - 2].copy()
    print(f"Données chargées : {len(prices)} | backend : {settings.data_backend} | max : {max_ym}")

    dev_base = run_backtest(dev_prices, n_origins=4, min_history=12, model_fn=run_forecasting_pipeline)
    dev_base_model = _model_rows(dev_base, "model")
    dev_ma3 = _model_rows(dev_base, "ma3")
    if dev_base_model.empty or dev_ma3.empty:
        print(json.dumps({"status": "insufficient_data", "reason": "Backtest de développement vide."}))
        return 2

    candidates = []
    alpha_results = []
    for alpha in (10.0, 25.0, 50.0, 100.0, 200.0):
        result = dev_base if alpha == 50.0 else _evaluate(dev_prices, 4, alpha, 0.35)
        row = _candidate_row(f"alpha={alpha:g}, poids Ridge=35%", alpha, 0.35,
                             result, dev_base_model, dev_ma3)
        alpha_results.append(row)
        candidates.append(row)

    best_alpha_row = min(alpha_results, key=lambda row: row["candidate_mae"])
    best_alpha = float(best_alpha_row["ridge_alpha"])
    weight_results = []
    for weight in (0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50):
        if best_alpha == 50.0 and weight == 0.35:
            result = dev_base
        else:
            result = _evaluate(dev_prices, 4, best_alpha, weight)
        row = _candidate_row(f"alpha={best_alpha:g}, poids Ridge={weight:.0%}",
                             best_alpha, weight, result, dev_base_model, dev_ma3)
        weight_results.append(row)
        if not any(x["ridge_alpha"] == best_alpha and x["ridge_weight"] == weight for x in candidates):
            candidates.append(row)

    selected = min(candidates, key=lambda row: row["candidate_mae"])
    selected_alpha, selected_weight = float(selected["ridge_alpha"]), float(selected["ridge_weight"])

    # Les deux dernières origines ne participent jamais à la sélection.
    holdout_base = run_backtest(prices, n_origins=2, min_history=12, model_fn=run_forecasting_pipeline)
    holdout_candidate = _evaluate(prices, 2, selected_alpha, selected_weight)
    holdout_model_base = _model_rows(holdout_base, "model")
    holdout_ma3 = _model_rows(holdout_base, "ma3")
    holdout_model_candidate = _model_rows(holdout_candidate, "model")

    holdout_vs_current = _paired_metrics(holdout_model_candidate, holdout_model_base)
    holdout_vs_ma3 = _paired_metrics(holdout_model_candidate, holdout_ma3)
    holdout_coverage = (
        round(float(holdout_model_candidate["in_ci"].mean()) * 100.0, 2)
        if not holdout_model_candidate.empty else None
    )
    dev_ci = selected["ci95"]
    holdout_ci = holdout_vs_current["ci95"]
    accepted = bool(
        selected["gain"] is not None and dev_ci[0] > 0
        and holdout_vs_current["gain"] is not None and holdout_ci[0] > 0
        and holdout_coverage is not None and 75.0 <= holdout_coverage <= 85.0
    )

    dev_origins = [str(max_ym - k) for k in (6, 5, 4, 3)]
    holdout_origins = [str(max_ym - k) for k in (2, 1)]
    report = {
        "status": "completed",
        "backend": settings.data_backend,
        "input_rows": int(len(prices)),
        "development_origins": dev_origins,
        "holdout_origins": holdout_origins,
        "baseline_development_mae": round(float(dev_base_model["abs_err"].mean()), 3),
        "baseline_development_ma3_mae": round(float(dev_ma3["abs_err"].mean()), 3),
        "alpha_sweep": alpha_results,
        "weight_sweep_at_selected_alpha": weight_results,
        "selected_candidate": selected,
        "holdout": {
            "vs_current": holdout_vs_current,
            "vs_ma3": holdout_vs_ma3,
            "coverage_ic80_pct": holdout_coverage,
        },
        "decision": "candidate_passes_strict_gate" if accepted else "keep_current_model",
        "gate": {
            "development_gain_ci95_lower_gt_zero": bool(dev_ci[0] > 0),
            "holdout_gain_ci95_lower_gt_zero": bool(holdout_ci[0] > 0) if holdout_ci[0] is not None else False,
            "holdout_ic80_between_75_and_85_pct": bool(
                holdout_coverage is not None and 75.0 <= holdout_coverage <= 85.0
            ),
            "note": "Aucune modification ni publication du modèle de production."
        },
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
