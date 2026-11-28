"""Ablation read-only des variables temporelles du modèle de prix."""
from __future__ import annotations

from dataclasses import replace
from functools import partial
from pathlib import Path
import sys
from unittest.mock import patch

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import src.data_loader as dl
from src.config import settings
from src.forecasting import run_forecasting_pipeline
from src.backtest import run_backtest
from src.seasonality import SERIES_KEYS

CANDIDATES = {
    "ret_3m seul": ("ret_3m",),
    "shock_1m seul": ("shock_1m",),
    "cycle annuel seul": ("month_sin", "month_cos"),
    "ret_3m + shock_1m": ("ret_3m", "shock_1m"),
    "ret_3m + cycle annuel": ("ret_3m", "month_sin", "month_cos"),
    "shock_1m + cycle annuel": ("shock_1m", "month_sin", "month_cos"),
    "toutes les variables": ("ret_3m", "shock_1m", "month_sin", "month_cos"),
}


def load_prices() -> pd.DataFrame:
    if settings.data_backend == "supabase_rest":
        audit_settings = replace(
            dl.settings, supabase_key="",
            supabase_service_key=settings.supabase_service_key,
        )
        with patch.object(dl, "settings", audit_settings):
            return dl.load_clean_markets()
    return dl.load_clean_markets()


def paired_metrics(base: pd.DataFrame, candidate: pd.DataFrame) -> dict:
    keys = SERIES_KEYS + ["origin"]
    a = base[base["method"] == "model"].copy()
    b = candidate[candidate["method"] == "model"].copy()
    m = a.merge(b, on=keys, suffixes=("_base", "_candidate"))
    if m.empty:
        raise RuntimeError("Aucun échantillon commun entre les deux modèles.")
    m["gain"] = m["abs_err_base"] - m["abs_err_candidate"]
    groups = m.groupby(SERIES_KEYS)["gain"].agg(["sum", "count"]).to_numpy()
    rng = np.random.default_rng(42)
    idx = rng.integers(0, len(groups), size=(2000, len(groups)))
    boot = groups[idx, 0].sum(axis=1) / groups[idx, 1].sum(axis=1)
    return {
        "n": len(m),
        "base_mae": float(m["abs_err_base"].mean()),
        "candidate_mae": float(m["abs_err_candidate"].mean()),
        "base_mape": float(m["pct_err_base"].mean()),
        "candidate_mape": float(m["pct_err_candidate"].mean()),
        "gain": float(m["gain"].mean()),
        "ci_low": float(np.percentile(boot, 2.5)),
        "ci_high": float(np.percentile(boot, 97.5)),
        "coverage": float(m["in_ci_candidate"].mean() * 100.0),
    }


def evaluate(data: pd.DataFrame, n_origins: int, baseline: pd.DataFrame, features: tuple[str, ...]) -> dict:
    candidate = run_backtest(
        data, n_origins=n_origins, min_history=12,
        model_fn=partial(run_forecasting_pipeline, temporal_features=features),
    )
    return paired_metrics(baseline, candidate)


def show(label: str, result: dict) -> None:
    verdict = (
        "AMÉLIORATION démontrée" if result["ci_low"] > 0
        else "DÉGRADATION démontrée" if result["ci_high"] < 0
        else "gain non démontré"
    )
    print(
        f"{label:28} MAE {result['candidate_mae']:8.2f} | "
        f"gain {result['gain']:+7.2f} [{result['ci_low']:+.2f}; {result['ci_high']:+.2f}] | "
        f"MAPE {result['candidate_mape']:5.2f}% | IC80 {result['coverage']:5.2f}% | {verdict}"
    )


def main() -> None:
    prices = load_prices()
    if prices.empty:
        raise RuntimeError("Aucune donnée de marché chargée.")
    print(f"Données chargées : {len(prices)} | backend : {settings.data_backend}")
    max_month = prices["year_month"].max()
    development = prices[prices["year_month"] <= max_month - 2].copy()
    periods = (
        ("DÉVELOPPEMENT — 4 ORIGINES", development, 4),
        ("VALIDATION INDÉPENDANTE — 2 ORIGINES", prices, 2),
    )
    for label, data, origins in periods:
        baseline = run_backtest(
            data, n_origins=origins, min_history=12,
            model_fn=run_forecasting_pipeline,
        )
        print(f"\n=== {label} ===")
        base_rows = baseline[baseline["method"] == "model"]
        print(f"Référence MAE : {base_rows['abs_err'].mean():.2f} XAF/kg")
        results = {}
        for name, features in CANDIDATES.items():
            results[name] = evaluate(data, origins, baseline, features)
            show(name, results[name])
        print("\nMeilleur résultat MAE (diagnostic, pas une sélection automatique) :")
        best = min(results, key=lambda name: results[name]["candidate_mae"])
        show(best, results[best])

    print("\nAucune écriture en base, aucun changement du modèle de production.")


if __name__ == "__main__":
    main()
