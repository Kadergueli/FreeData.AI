"""Assembleur d'étude de marché PRO 100 % ancré sur MarketDataProvider et business_engine (zéro hallucination)."""
from __future__ import annotations

import uuid
from datetime import datetime, timezone
from typing import Optional

from src.ai_agent import MarketDataProvider, _clean_float
from src.business_engine import build_professional_business_plan
from src.disclaimers import CREDIT_PASSPORT_DISCLAIMER
from src.study_context import StudyContext


def build_market_study_dossier(
    provider: MarketDataProvider,
    commodity: str,
    origin_province: str,
    dest_province: Optional[str] = None,
    capital_xaf: float = 1_000_000.0,
    transport_cost_per_kg: float = 25.0,
    loss_rate_pct: float = 5.0,
    monthly_fixed_costs_xaf: float = 35_000.0,
    transport_is_user_provided: bool = False,
    capital_is_user_provided: bool = True,
    promoter_name: Optional[str] = None,
    user_instructions: Optional[list[str]] = None,
    study_context: Optional[dict] = None,
) -> dict:
    """Construit le dossier structuré complet à partir des seules données vérifiées disponibles et du StudyContext."""
    ctx = StudyContext.from_dict(study_context) if study_context else StudyContext()
    merged_instructions: list[str] = []
    for inst in list(ctx.user_instructions) + list(user_instructions or []):
        if inst and inst not in merged_instructions:
            merged_instructions.append(inst)
    eff_promoter = promoter_name or ctx.promoter_info.get("name")
    reinvest_flag = ctx.budget_and_assumptions.get("reinvest") if study_context else None
    zero_capex_flag = ctx.budget_and_assumptions.get("zero_capex") if study_context else None
    resolved_comm = provider.resolve_commodity(commodity) or commodity
    comm_fr = provider.fr_commodity(resolved_comm)
    orig = provider.prov_lookup.get(origin_province.strip().lower(), origin_province) if hasattr(provider, "prov_lookup") else origin_province
    dest = (
        provider.prov_lookup.get(dest_province.strip().lower(), dest_province)
        if (dest_province and hasattr(provider, "prov_lookup"))
        else dest_province
    )

    study_id = f"FD-{datetime.now(timezone.utc).strftime('%Y%m%d')}-{uuid.uuid4().hex[:6].upper()}"
    generated_at_utc = datetime.now(timezone.utc).isoformat(timespec="seconds")

    # 1. Données de prix & prévisions (origine & destination)
    fc_orig = provider.get_forecasts(province=orig, commodity=resolved_comm)
    fc_dest = provider.get_forecasts(province=dest, commodity=resolved_comm) if dest else {}
    buy_price = provider._median_province_commodity_price(orig, resolved_comm, "observed")
    sell_price = provider._median_province_commodity_price(dest, resolved_comm, "forecast") if dest else None

    if buy_price is None:
        raise ValueError(f"Aucune donnée de prix vérifiée pour {comm_fr} à {orig}.")

    # 2. Indice de stabilité marché (Market Risk & Stability Index)
    cp_info = provider.get_credit_passport(province=orig, commodity=resolved_comm, loan_amount=int(capital_xaf))
    cp_rec = (cp_info.get("records") or [{}])[0]
    vol_cv = _clean_float(cp_rec.get("cv_pct"))
    c_score = _clean_float(cp_rec.get("credit_score"))

    # 3. Anomalies & Saisonnalité réelles
    anomalies_list: list[dict] = []
    anom_df = getattr(provider, "anomalies_df", None)
    if anom_df is None:
        anom_df = getattr(provider, "anomalies", None)
    if anom_df is not None and not anom_df.empty:
        sub_a = anom_df[
            (anom_df["province"] == orig) & (anom_df["commodity_std"] == resolved_comm)
        ].head(5)
        anomalies_list = sub_a.where(sub_a.notna(), None).to_dict(orient="records")
    study_book = getattr(provider, "_studies", None)
    if study_book is None:
        study_book = getattr(provider, "studies", None)
    season_study = study_book.get(resolved_comm, orig) if study_book is not None else None

    # 4. Sources documentaires RAG réelles (aucune source inventée)
    rag_query = f"{comm_fr} {orig} {dest or ''}".strip()
    rag_chunks = provider.retrieve_rag_chunks(rag_query, match_count=3)
    sources = [
        {
            "titre": c.get("titre"),
            "editeur": c.get("editeur"),
            "page": c.get("page"),
            "url_source": c.get("url_source"),
        }
        for c in rag_chunks
    ]

    # 5. Modèle financier déterministe Central + 3 Scénarios (Prudent / Central / Favorable)
    fc_target_recs = (fc_dest.get("records") if fc_dest else None) or (fc_orig.get("records") or [])
    t1_vals = [v for v in (_clean_float(r.get("forecast_t1")) for r in fc_target_recs) if v is not None]
    predicted_t1_sell = round(sum(t1_vals) / len(t1_vals), 1) if t1_vals else None
    obs_vals = [v for v in (_clean_float(r.get("last_observed_price")) for r in fc_target_recs) if v is not None]
    max_obs_dest = round(max(obs_vals), 1) if (dest and obs_vals) else None
    effective_central_sell = sell_price if sell_price is not None else (predicted_t1_sell if predicted_t1_sell is not None else buy_price)

    central_bp = build_professional_business_plan(
        commodity=resolved_comm,
        commodity_fr=comm_fr,
        origin_province=orig,
        dest_province=dest,
        buy_price_per_kg=buy_price,
        sell_price_per_kg=effective_central_sell,
        volatility_cv_pct=vol_cv,
        credit_score=c_score,
        capital_xaf=capital_xaf,
        transport_cost_per_kg=transport_cost_per_kg,
        loss_rate_pct=loss_rate_pct,
        monthly_fixed_costs_xaf=monthly_fixed_costs_xaf,
        user_instructions=merged_instructions,
        reinvest=reinvest_flag,
        zero_capex=zero_capex_flag,
        predicted_t1_sell_price_per_kg=predicted_t1_sell,
        max_observed_dest_price_per_kg=max_obs_dest,
        observed_sell_price_per_kg=provider._median_province_commodity_price(dest, resolved_comm, "observed") if dest else None,
    )

    eff_sell = (
        central_bp["unit_economics"]["sell_price_per_kg"]
        if central_bp["unit_economics"]["sell_price_per_kg"] is not None
        else central_bp["unit_economics"]["target_sell_price_per_kg"]
    )
    prudent_bp = build_professional_business_plan(
        commodity=resolved_comm,
        commodity_fr=comm_fr,
        origin_province=orig,
        dest_province=dest,
        buy_price_per_kg=round(buy_price * 1.10, 1),
        sell_price_per_kg=round(eff_sell * 0.90, 1),
        volatility_cv_pct=vol_cv,
        credit_score=c_score,
        capital_xaf=capital_xaf,
        transport_cost_per_kg=round(transport_cost_per_kg * 1.25, 1),
        loss_rate_pct=min(50.0, round(loss_rate_pct * 1.5, 1)),
        monthly_fixed_costs_xaf=monthly_fixed_costs_xaf,
        user_instructions=merged_instructions,
        reinvest=reinvest_flag,
        zero_capex=zero_capex_flag,
    )
    favorable_bp = build_professional_business_plan(
        commodity=resolved_comm,
        commodity_fr=comm_fr,
        origin_province=orig,
        dest_province=dest,
        buy_price_per_kg=round(buy_price * 0.95, 1),
        sell_price_per_kg=round(eff_sell * 1.05, 1),
        volatility_cv_pct=vol_cv,
        credit_score=c_score,
        capital_xaf=capital_xaf,
        transport_cost_per_kg=transport_cost_per_kg,
        loss_rate_pct=max(1.0, round(loss_rate_pct * 0.7, 1)),
        monthly_fixed_costs_xaf=monthly_fixed_costs_xaf,
        user_instructions=merged_instructions,
        reinvest=reinvest_flag,
        zero_capex=zero_capex_flag,
    )

    scenarios = [
        {
            "name": "Prudent",
            "buy_price_per_kg": prudent_bp["unit_economics"]["buy_price_per_kg"],
            "sell_price_per_kg": prudent_bp["unit_economics"]["sell_price_per_kg"],
            "transport_cost_per_kg": prudent_bp["unit_economics"]["transport_cost_per_kg"],
            "loss_rate_pct": prudent_bp["unit_economics"]["loss_rate_pct"],
            "net_profit_cycle1_xaf": prudent_bp["unit_economics"]["net_profit_cycle1_xaf"],
            "roi_cycle1_pct": prudent_bp["unit_economics"]["roi_cycle1_pct"],
        },
        {
            "name": "Central",
            "buy_price_per_kg": central_bp["unit_economics"]["buy_price_per_kg"],
            "sell_price_per_kg": eff_sell,
            "transport_cost_per_kg": central_bp["unit_economics"]["transport_cost_per_kg"],
            "loss_rate_pct": central_bp["unit_economics"]["loss_rate_pct"],
            "net_profit_cycle1_xaf": central_bp["unit_economics"]["net_profit_cycle1_xaf"],
            "roi_cycle1_pct": central_bp["unit_economics"]["roi_cycle1_pct"],
        },
        {
            "name": "Favorable",
            "buy_price_per_kg": favorable_bp["unit_economics"]["buy_price_per_kg"],
            "sell_price_per_kg": favorable_bp["unit_economics"]["sell_price_per_kg"],
            "transport_cost_per_kg": favorable_bp["unit_economics"]["transport_cost_per_kg"],
            "loss_rate_pct": favorable_bp["unit_economics"]["loss_rate_pct"],
            "net_profit_cycle1_xaf": favorable_bp["unit_economics"]["net_profit_cycle1_xaf"],
            "roi_cycle1_pct": favorable_bp["unit_economics"]["roi_cycle1_pct"],
        },
    ]

    # 6. Données manquantes, traçabilité dynamique & réserves explicites (zéro hallucination)
    all_fc_recs = (fc_orig.get("records") or []) + (fc_dest.get("records") or [])
    src_names = sorted({str(r.get("source")).strip() for r in all_fc_recs if r.get("source")})
    obs_months = sorted({str(r.get("last_observed_month")).strip() for r in all_fc_recs if r.get("last_observed_month")})
    hist_df = getattr(provider, "hist_df", None)
    obs_count = len(all_fc_recs)
    if hist_df is not None and not hist_df.empty and "commodity_std" in hist_df.columns:
        provs = [p for p in (orig, dest) if p]
        sub_h = hist_df[(hist_df["commodity_std"] == resolved_comm) & (hist_df["province"].isin(provs))]
        if not sub_h.empty:
            obs_count = int(len(sub_h))
    data_traceability = {
        "observed_sources": ", ".join(src_names) if src_names else "Source primaire non renseignée dans le jeu de données",
        "latest_observed_date": obs_months[-1] if obs_months else "Non renseignée",
        "observation_count": obs_count,
        "dataset_id": f"{resolved_comm.upper()}-{orig.upper()}" + (f"-{dest.upper()}" if dest else ""),
        "logistics_source": (
            "Paramètres saisis par le promoteur"
            if transport_is_user_provided
            else f"Hypothèses standards indicatives FreeData.AI (Fret {transport_cost_per_kg:g} XAF/kg, Pertes {loss_rate_pct:g}%) à confirmer sur le terrain"
        ),
    }

    data_gaps = [
        "Les données FreeData.AI couvrent les prix de marché : les volumes de demande des ménages et les parts de marché des concurrents ne sont pas mesurés.",
        "Frais non inclus automatiquement dans les charges fixes standards : taxes communales, assurance, intérêts de financement et gardiennage spécifique.",
    ]
    if not transport_is_user_provided:
        data_gaps.append(
            f"Coût de transport basé sur l'hypothèse indicative de {transport_cost_per_kg:g} XAF/kg (à confirmer par devis transporteur)."
        )
    if not season_study:
        data_gaps.append("Étude saisonnière 12 mois indisponible pour cette combinaison province/produit.")

    provenance = {
        "buy_price_per_kg": "retrieved_from_dataset",
        "sell_price_per_kg": "retrieved_from_dataset" if sell_price is not None else "forecast_t1_or_local_observed",
        "capital_xaf": "user_provided" if capital_is_user_provided else "default_assumption",
        "transport_cost_per_kg": "user_provided" if transport_is_user_provided else "default_assumption",
        "market_stability_index": "retrieved_from_dataset" if c_score is not None else "unavailable",
        "financial_scenarios": "calculated_deterministic",
    }

    # 7. Validation de conformité aux exigences (Requirement Compliance)
    unsupported_sections: dict[str, str] = {}
    for sec in ctx.required_sections:
        if sec == "competitor_analysis":
            unsupported_sections[sec] = (
                "Non mesuré quantitativement : FreeData.AI ne suit ni les parts de marché ni les prix individuels des concurrents. "
                "Une vérification terrain auprès des acteurs locaux est requise."
            )
        elif sec == "marketing":
            unsupported_sections[sec] = (
                "Les volumes de demande des ménages et parts de marché ne sont pas mesurés : remplacé par la Stratégie Commerciale & Plan de Validation Terrain."
            )
    requirement_compliance = {
        "requested_sections": list(ctx.required_sections),
        "excluded_sections": list(ctx.excluded_sections),
        "unsupported_sections": unsupported_sections,
        "objectives_applied": list(ctx.objectives),
        "target_customers_applied": list(ctx.target_customers),
        "operational_constraints_applied": list(ctx.operational_constraints),
        "financial_assumptions_visible": True,
        "data_sources_documented": True,
    }

    dossier = {
        "study_id": study_id,
        "generated_at_utc": generated_at_utc,
        "tier": "premium",
        "promoter_name": eff_promoter or "Non précisé",
        "commodity": resolved_comm,
        "commodity_fr": comm_fr,
        "origin_province": orig,
        "dest_province": dest,
        "market_data": {
            "origin_forecasts": fc_orig.get("records", [])[:5],
            "destination_forecasts": fc_dest.get("records", [])[:5] if fc_dest else [],
            "market_stability": cp_rec,
            "market_stability_disclaimer": CREDIT_PASSPORT_DISCLAIMER,
            "recent_anomalies": anomalies_list,
            "seasonality": season_study,
        },
        "business_plan": central_bp,
        "scenarios": scenarios,
        "sources": sources,
        "data_traceability": data_traceability,
        "user_instructions": merged_instructions,
        "study_context": ctx.to_dict(),
        "requirement_compliance": requirement_compliance,
        "data_gaps": data_gaps,
        "provenance": provenance,
    }
    from src.reports.qa_validator import validate_market_study_report
    dossier["validation"] = validate_market_study_report(dossier)
    return dossier

