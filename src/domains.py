"""Modular Multi-Domain Architecture (Chad Data Domains) and Unified Tool Routing for FreeData.AI.

Single source of truth shared by ExploreScreen (/api/v1/metadata), ChatScreen, SettingsScreen,
Admin AI Control Center, and the ML Benchmark Studio.
"""
from __future__ import annotations

import re
import threading
import unicodedata
from dataclasses import asdict, dataclass
from typing import Any, Optional


def _norm(text: str) -> str:
    decomposed = unicodedata.normalize("NFKD", text or "")
    return "".join(ch for ch in decomposed if not unicodedata.combining(ch)).lower()


@dataclass(frozen=True)
class DomainModule:
    domain_id: str
    label_fr: str
    description: str
    instructions: str
    allowed_tools: tuple[str, ...]
    knowledge_sources: tuple[str, ...]
    supported_workflows: tuple[str, ...]
    output_formats: tuple[str, ...]
    data_status: str = "in_preparation"  # "operational" | "in_preparation"
    required_tier: str = "free"
    ml_models: tuple[str, ...] = ()
    rag_collections: tuple[str, ...] = ()
    analytical_operations: tuple[str, ...] = ()
    execution_pipeline: str = "rag_llm"  # "chad_agent" | "ml_orchestrator" | "rag_llm"

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    def to_metadata_dict(self) -> dict[str, Any]:
        return {
            "slug": self.domain_id,
            "label": self.label_fr,
            "status": self.data_status,
            "description": self.description,
        }


class DomainRegistry:
    """Extensible registry of Chad data domains sharing FreeData.AI's core LLM, RAG, ML, and Analytics engines."""

    _lock = threading.Lock()
    _active_overrides: dict[str, bool] = {}
    _usage_counts: dict[str, int] = {}

    MODULES: dict[str, DomainModule] = {
        "markets_and_prices": DomainModule(
            domain_id="markets_and_prices",
            label_fr="Marchés et prix des produits",
            description="Catalogue en cours d'exploitation : marchés, produits, provinces et sources de données au Tchad.",
            instructions=(
                "Ancre chaque analyse sur les données vérifiées des marchés du Tchad (XAF/kg, provinces, "
                "prévisions t+1, fourchette indicative non validée, alertes, saisonnalité et passeport crédit) sans inventer de chiffre."
            ),
            allowed_tools=("chad_market_agent", "business_engine", "analytics_query", "ml_forecast", "study_builder", "rag_hybrid"),
            knowledge_sources=("table_ml_forecasts", "table_ml_credit_passport", "table_ml_seasonality_studies", "DATA_CATALOG.md"),
            supported_workflows=("price_forecast", "arbitrage", "seasonality", "feasibility_study", "risk_scoring"),
            output_formats=("markdown", "pdf"),
            data_status="operational",
            ml_models=("ridge_price_regressor", "kmeans_market_clusterer", "risk_grade_classifier"),
            rag_collections=("chad_market_docs", "methodology_docs", "user_private_docs"),
            analytical_operations=("price_forecast", "spatial_arbitrage", "seasonality_profile", "anomaly_detection", "unit_economics"),
            execution_pipeline="chad_agent",
        ),
        "agriculture": DomainModule(
            domain_id="agriculture",
            label_fr="Agriculture",
            description="Pré-diagnostic agro-climatique IDW (12 pôles), audits parcellaires (50/30/20) et indicateurs agricoles/prix du Tchad.",
            instructions=(
                "Reste strictement dans le contexte agricole du Tchad. Appuie-toi UNIQUEMENT sur les indicateurs disponibles : humidité de la zone "
                "racinaire, humidité de surface et rayonnement photosynthétique (NASA POWER Agro, 12 pôles, mensuel 2020–2026), les indicateurs "
                "nationaux World Bank (rendement céréalier moyen 2020–2024 : 834,6 kg/ha), et les prévisions WFP/FEWS NET sur les 4 cultures "
                "validées (millet, sorghum, maize, groundnut_raw) avec MAPE. "
                "Méthodologie officielle FreeData.td : interpolation spatiale GPS IDW sur les 3 pôles les plus proches (w_i = 1/d_i^2), "
                "distance routière Haversine × 1,25, décote bord-champ (8 % ≤ 15 km, 15 % 15–50 km, 22 % > 50 km), et scoring unifié sur 100 "
                "(50 pts Eau/Climat + 30 pts Sol [plafonné à 15/30 sans mesure labo] + 20 pts Marché/Logistique). "
                "Cite toujours la source, la période et le niveau de confiance. Les précipitations moyennes quotidiennes et températures "
                "mensuelles proviennent de NASA POWER et Copernicus ERA5-Land à l'échelle régionale ; leurs séries restent séparées par source et ne sont ni des mesures parcellaires ni des prévisions météo. "
                "Ne transforme pas mm/jour en cumul mensuel sans tenir compte du nombre de jours du mois. N'en déduis pas un rendement agricole "
                "sans modèle validé et données de terrain."
            ),
            allowed_tools=("chad_market_agent", "analytics_query", "ml_forecast", "rag_hybrid"),
            knowledge_sources=("table_agro_indicators", "table_ml_forecasts", "table_ml_seasonality_studies", "METHODOLOGY.md"),
            supported_workflows=("zone_prediagnostic", "water_deficit_watch", "price_forecast", "seasonality", "crop_analysis"),
            output_formats=("markdown", "pdf"),
            data_status="operational",
            ml_models=("ridge_price_regressor",),
            rag_collections=("chad_market_docs", "user_private_docs"),
            analytical_operations=("zone_prediagnostic", "soil_wetness_anomaly", "seasonality_profile", "price_forecast"),
            execution_pipeline="chad_agent",
        ),
        "economy": DomainModule(
            domain_id="economy",
            label_fr="Économie",
            description="Indicateurs et tendances économiques du Tchad.",
            instructions=(
                "Analyse dans le contexte économique du Tchad (XAF/FCFA, inflation alimentaire, risque crédit, rentabilité). "
                "Ne cite aucun indicateur macroéconomique non sourcé ; appuie-toi sur les données disponibles et documents fournis."
            ),
            allowed_tools=("chad_market_agent", "business_engine", "analytics_query", "credit_passport", "rag_hybrid"),
            knowledge_sources=("table_ml_credit_passport", "table_ml_forecasts", "DATA_CATALOG.md"),
            supported_workflows=("risk_scoring", "cashflow_projection", "inflation_trends"),
            output_formats=("markdown", "pdf"),
            data_status="in_preparation",
            ml_models=("risk_grade_classifier",),
            rag_collections=("financial_methodology", "user_private_docs"),
            analytical_operations=("risk_grading", "break_even", "regional_comparison"),
            execution_pipeline="chad_agent",
        ),
        "health": DomainModule(
            domain_id="health",
            label_fr="Santé",
            description="Données de santé et de vulnérabilité au Tchad.",
            instructions=(
                "Reste dans le contexte sanitaire et de vulnérabilité du Tchad. Les données structurées Santé sont en préparation : "
                "analyse prioritairement les documents fournis par l'utilisateur et n'invente aucune statistique sanitaire."
            ),
            allowed_tools=("rag_hybrid", "llm_reasoning"),
            knowledge_sources=("DATA_CATALOG.md", "METHODOLOGY.md"),
            supported_workflows=("document_analysis", "vulnerability_synthesis"),
            output_formats=("markdown",),
            data_status="in_preparation",
            rag_collections=("platform_docs", "user_private_docs"),
            analytical_operations=("document_synthesis",),
            execution_pipeline="rag_llm",
        ),
        "population": DomainModule(
            domain_id="population",
            label_fr="Population",
            description="Données démographiques et sociales du Tchad.",
            instructions=(
                "Reste dans le contexte démographique et social du Tchad (provinces, démographie, accès aux services). "
                "Les données structurées Population sont en préparation : n'invente aucun chiffre démographique non sourcé."
            ),
            allowed_tools=("rag_hybrid", "llm_reasoning"),
            knowledge_sources=("DATA_CATALOG.md", "METHODOLOGY.md"),
            supported_workflows=("document_analysis", "demographic_synthesis"),
            output_formats=("markdown",),
            data_status="in_preparation",
            rag_collections=("platform_docs", "user_private_docs"),
            analytical_operations=("document_synthesis",),
            execution_pipeline="rag_llm",
        ),
        "environment": DomainModule(
            domain_id="environment",
            label_fr="Environnement",
            description="Observations climatiques régionales NASA POWER et Copernicus ERA5-Land pour le Tchad.",
            instructions=(
                "Reste dans le contexte environnemental et climatique du Tchad. Les séries structurées NASA POWER et Copernicus ERA5-Land "
                "sont disponibles dans table_agro_indicators pour 23 pôles/régions : précipitations moyennes quotidiennes (mm/jour) et "
                "températures moyennes, minimales et maximales mensuelles (°C). Consulte les observations et leur provenance ; garde les "
                "sources séparées, distingue observation historique et prévision, et ne présente jamais ces données régionales comme des mesures parcellaires. "
                "Copernicus commence en novembre 2025 : ne calcule pas d'anomalie par rapport à 2020–2023 lorsque la période de référence manque."
            ),
            allowed_tools=("rag_hybrid", "analytics_query", "llm_reasoning"),
            knowledge_sources=("table_agro_indicators", "DATA_CATALOG.md", "METHODOLOGY.md"),
            supported_workflows=("regional_climate_observations", "rainfall_temperature_trends", "environmental_risk_synthesis"),
            output_formats=("markdown",),
            data_status="operational",
            rag_collections=("platform_docs", "user_private_docs"),
            analytical_operations=("climate_series", "regional_climate_profile", "document_synthesis"),
            execution_pipeline="chad_agent",
        ),
        "infrastructure": DomainModule(
            domain_id="infrastructure",
            label_fr="Infrastructures",
            description="Transport, routes et services essentiels au Tchad.",
            instructions=(
                "Reste dans le contexte des infrastructures au Tchad (routes, énergie, eau, télécoms, services essentiels). "
                "Les données structurées Infrastructures sont en préparation : analyse les documents fournis sans inventer de statistiques."
            ),
            allowed_tools=("rag_hybrid", "llm_reasoning"),
            knowledge_sources=("DATA_CATALOG.md", "METHODOLOGY.md"),
            supported_workflows=("document_analysis", "infrastructure_synthesis"),
            output_formats=("markdown",),
            data_status="in_preparation",
            rag_collections=("platform_docs", "user_private_docs"),
            analytical_operations=("document_synthesis",),
            execution_pipeline="rag_llm",
        ),
        "transport": DomainModule(
            domain_id="transport",
            label_fr="Transport",
            description="Flux et mobilité des biens et des personnes au Tchad.",
            instructions=(
                "Reste dans le contexte logistique et transport au Tchad (corridors, coûts de fret inter-provinces, mobilité). "
                "Les données structurées Transport sont en préparation : utilise les paramètres de transport fournis sans inventer de tarifs."
            ),
            allowed_tools=("rag_hybrid", "llm_reasoning"),
            knowledge_sources=("DATA_CATALOG.md", "METHODOLOGY.md"),
            supported_workflows=("document_analysis", "logistics_synthesis"),
            output_formats=("markdown",),
            data_status="in_preparation",
            rag_collections=("platform_docs", "user_private_docs"),
            analytical_operations=("document_synthesis",),
            execution_pipeline="rag_llm",
        ),
    }

    _DOMAIN_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
        ("health", re.compile(r"\b(?:sante|health|hopital|hospital|maladie|disease|epidemie|epidemic|vaccination|nutrition|malnutrition|vulnerabilite\s+sanitaire|paludisme|malaria)\b")),
        ("population", re.compile(r"\b(?:population|demograph\w*|recensement|census|natalite|mortalite|menages|households|urbanisation|urbanization|jeunesse|youth)\b")),
        ("agriculture", re.compile(r"\b(?:agriculture|agricultural|agricole|agro|agro-climatique|agroclimatique|agro-climatic|agroclimatic|pre-diagnostic|pre-diagnosis|prediagnosis|humidite|moisture|racinaire|root\s+zone|sol|sols|soil|rayonnement|radiation|hydrique|hydric|semis|sowing|parcelle|plot-level|plot|agronome|agronomist|nasa\s+power|cerealier|cerealiere|cereal|recolte|harvest|semence|seeds?|rendement|yield|campagne\s+agricole|cultivateur|farmer|farming|eleveur|elevage|livestock|pluie|rainfall)\b")),
        ("environment", re.compile(r"\b(?:environnement|environment|climat|climate|climatique|climatic|temperature|temperatures|precipitation|precipitations|pluie|rainfall|pluviometrie|secheresse|drought|inondation|flood|desertification|lac\s+tchad|lake\s+chad|ecologie|ecology|copernicus|era5|nasa\s+power)\b")),
        ("infrastructure", re.compile(r"\b(?:infrastructure|electricite|electricity|eau\s+potable|drinking\s+water|forage|borehole|reseau\s+routier|road\s+network|pont|bridge|energie|energy|service\s+essentiel)\b")),
        ("transport", re.compile(r"\b(?:transport|fret|freight|corridor|camion|truck|mobilite|mobility|logistique|logistics|route\s+commerciale|acheminement)\b")),
        ("economy", re.compile(r"\b(?:economie|economy|economique|economic|inflation|pib|gdp|tresorerie|cashflow|bfr|capex|point\s+mort|break-even|roi|rentabilite|profitability|credit\s+passport|financement|financing|banque|bank|microfinance)\b")),
        ("markets_and_prices", re.compile(r"\b(?:marche|market|prix|price|prices|mil|millet|sorgho|sorghum|mais|maize|riz|rice|arachide|groundnut|niebe|cowpea|sesame|xaf|fcfa|prevision|forecast|arbitrage|negoce|tchad|chad|n'djamena|ndjamena|moundou|sarh|abeche|salamat|batha|ouaddai|kanem)\b")),
    ]

    @classmethod
    def register_domain(
        cls,
        module: DomainModule,
        *,
        pattern: Optional[str] = None,
        active: bool = True,
    ) -> DomainModule:
        """Dynamically registers a new Chad data domain without modifying the Chat Engine."""
        with cls._lock:
            cls.MODULES[module.domain_id] = module
            cls._active_overrides[module.domain_id] = bool(active)
            if pattern:
                compiled = re.compile(pattern)
                cls._DOMAIN_PATTERNS = [
                    (d, p) for d, p in cls._DOMAIN_PATTERNS if d != module.domain_id
                ] + [(module.domain_id, compiled)]
        return module

    @classmethod
    def unregister_domain(cls, domain_id: str) -> None:
        with cls._lock:
            cls.MODULES.pop(domain_id, None)
            cls._active_overrides.pop(domain_id, None)
            cls._usage_counts.pop(domain_id, None)
            cls._DOMAIN_PATTERNS = [(d, p) for d, p in cls._DOMAIN_PATTERNS if d != domain_id]

    @classmethod
    def is_domain_active(cls, domain_id: str) -> bool:
        if domain_id not in cls.MODULES:
            return False
        with cls._lock:
            return cls._active_overrides.get(domain_id, True)

    @classmethod
    def set_domain_active(cls, domain_id: str, active: bool) -> dict[str, Any]:
        if domain_id not in cls.MODULES:
            raise KeyError(f"Domaine inconnu : {domain_id}")
        with cls._lock:
            cls._active_overrides[domain_id] = bool(active)
        return {"domain_id": domain_id, "active": bool(active)}

    @classmethod
    def record_usage(cls, domain_id: str) -> None:
        with cls._lock:
            cls._usage_counts[domain_id] = cls._usage_counts.get(domain_id, 0) + 1

    @classmethod
    def get_usage_counts(cls) -> dict[str, int]:
        with cls._lock:
            return dict(cls._usage_counts)

    @classmethod
    def list_domains(cls, *, include_inactive: bool = False) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        with cls._lock:
            for dom_id, m in cls.MODULES.items():
                is_active = cls._active_overrides.get(dom_id, True)
                if not include_inactive and not is_active:
                    continue
                d = m.to_dict()
                d["active"] = is_active
                d["usage_count"] = cls._usage_counts.get(dom_id, 0)
                out.append(d)
        return out

    @classmethod
    def metadata_domains(cls) -> tuple[dict[str, Any], list[dict[str, Any]]]:
        """Returns (active_domain, all_domains) in the exact schema expected by /api/v1/metadata & ExploreScreen."""
        all_meta = [m.to_metadata_dict() for m in cls.MODULES.values()]
        active = next((d for d in all_meta if d["status"] == "operational"), all_meta[0])
        return active, all_meta

    @classmethod
    def admin_summary(cls) -> dict[str, Any]:
        all_domains = cls.list_domains(include_inactive=True)
        active_count = sum(1 for d in all_domains if d["active"])
        return {
            "total_domains": len(all_domains),
            "active_domains": active_count,
            "inactive_domains": len(all_domains) - active_count,
            "domains": all_domains,
        }

    @classmethod
    def get_domain(cls, domain_id: str) -> DomainModule:
        if domain_id not in cls.MODULES:
            raise KeyError(f"Domaine inconnu : {domain_id}")
        return cls.MODULES[domain_id]

    @classmethod
    def classify_domain(cls, query: str, explicit_domain: Optional[str] = None) -> DomainModule:
        if explicit_domain and explicit_domain in cls.MODULES:
            return cls.MODULES[explicit_domain]
        q_norm = _norm(query)
        for dom_id, pat in cls._DOMAIN_PATTERNS:
            if dom_id in cls.MODULES and cls.is_domain_active(dom_id) and pat.search(q_norm):
                return cls.MODULES[dom_id]
        return cls.MODULES["markets_and_prices"]
