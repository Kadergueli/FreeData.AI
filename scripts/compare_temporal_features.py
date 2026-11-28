"""Compare le modèle actuel à un candidat avec variables temporelles, sans écriture en base."""
from __future__ import annotations

from dataclasses import replace
from functools import partial
from unittest.mock import patch
from pathlib import Path
import sys

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import src.data_loader as dl
from src.config import settings
from src.forecasting import run_forecasting_pipeline
from src.backtest import run_backtest
from src.seasonality import SERIES_KEYS


def load_prices() -> pd.DataFrame:
    # Même accès temporaire en lecture seule utilisé par les audits précédents.
    if settings.data_backend == "supabase_rest":
        audit_settings = replace(
            dl.settings,
            supabase_key="",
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
        "candidate_coverage": float(m["in_ci_candidate"].mean() * 100.0),
    }


def compare_period(label: str, data: pd.DataFrame, n_origins: int) -> dict:
    baseline = run_backtest(
        data, n_origins=n_origins, min_history=12,
        model_fn=run_forecasting_pipeline,
    )
    temporal = run_backtest(
        data, n_origins=n_origins, min_history=12,
        model_fn=partial(run_forecasting_pipeline, use_temporal_features=True),
    )
    result = paired_metrics(baseline, temporal)
    print(f"\\n=== {label} ===")
    print(f"Comparaisons communes : {result['n']}")
    print(f"MAE modèle actuel     : {result['base_mae']:.2f} XAF/kg")
    print(f"MAE candidat temporel : {result['candidate_mae']:.2f} XAF/kg")
    print(f"MAPE actuel / candidat: {result['base_mape']:.2f}% / {result['candidate_mape']:.2f}%")
    print(f"Gain candidat         : {result['gain']:.2f} XAF/kg")
    print(f"IC95                  : [{result['ci_low']:.2f} ; {result['ci_high']:.2f}]")
    print(f"Couverture IC80 candidat: {result['candidate_coverage']:.2f}%")
    if result["ci_low"] > 0:
        print("VERDICT : amélioration statistiquement soutenue.")
    elif result["ci_high"] < 0:
        print("VERDICT : candidat rejeté, dégradation statistiquement soutenue.")
    else:
        print("VERDICT : amélioration non démontrée.")
    return result


def main() -> None:
    prices = load_prices()
    if prices.empty:
        raise RuntimeError("Aucune donnée de marché chargée.")
    print(f"Données chargées : {len(prices)} | backend : {settings.data_backend}")
    max_month = prices["year_month"].max()

    # Sélection sur les 4 premières origines, validation indépendante sur les 2 dernières.
    development = prices[prices["year_month"] <= max_month - 2].copy()
    dev = compare_period("DÉVELOPPEMENT — 4 ORIGINES", development, 4)
    holdout = compare_period("VALIDATION INDÉPENDANTE — 2 ORIGINES", prices, 2)

    print("\\n=== DÉCISION ===")
    if holdout["ci_low"] > 0:
        print("Candidat à retenir pour une revue approfondie ; pas de déploiement automatique.")
    elif holdout["ci_high"] < 0:
        print("Conserver le modèle actuel. Le candidat temporel est rejeté.")
    else:
        print("Conserver le modèle actuel : le gain n'est pas établi.")
    print("Développement et validation sont des diagnostics read-only ; aucune donnée ni aucun modèle de production n'a été modifié.")


if __name__ == "__main__":
    main()
