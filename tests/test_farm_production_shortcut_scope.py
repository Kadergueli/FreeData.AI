import pandas as pd

from src.ai_agent import FreeDataAIAgent, extract_client_state


def _farm_context(mode: str) -> dict:
    return {
        "context_version": 1,
        "project_profile": "agricultural_production",
        "product_activity": {
            "commodity": "Millet",
            "activity_type": "farm_production",
            "area_hectares": 2,
            "yield_kg_ha": 2000,
            "yield_source": "operator_input",
            "production_kg": 4000,
        },
        "geography": {
            "origin_province": "Salamat",
            "provinces_mentioned": ["Salamat"],
        },
        "budget_and_assumptions": {
            "capital_xaf": None,
            "opex_total_xaf": 66400,
            "capex_total_xaf": 600000,
            "total_investment_xaf": 666400,
            "loan_amount_requested_xaf": 600000,
            "loan_status": "requested_unverified",
            "interest_rate_pct": 15,
            "repayment_schedule_confirmed": False,
            "shortcut_mode": mode,
            "farm_account_scenarios": [
                {
                    "label": "Scénario central",
                    "farmgate_price_xaf_kg": 203.3,
                    "gross_revenue_xaf": 813200,
                    "ebitda_margin_xaf": 746800,
                    "net_profit_after_capex_xaf": 146800,
                    "roi_on_opex_pct": 1124.1,
                    "dscr": None,
                }
            ],
        },
        "objectives": ["Préparer un business plan agricole"],
        "missing_information": [
            "capital_xaf",
            "own_equity_xaf",
            "loan_approval_status",
            "repayment_schedule",
        ],
    }


def _agent() -> FreeDataAIAgent:
    return FreeDataAIAgent(pd.DataFrame(), pd.DataFrame(), pd.DataFrame())


def test_farm_production_business_plan_shortcut_never_uses_trade_business_engine():
    response = _agent().answer(
        "Prépare un business plan agricole et un dossier de financement pour cette exploitation.",
        study_context=_farm_context("business_plan"),
    )

    assert response["intent"] == "farm_production_plan_scope"
    assert "production à la ferme" in response["reply"].lower()
    assert "ne pas utiliser le modèle de négoce" in response["reply"].lower()
    assert "business plan agricole complet" in response["reply"].lower()
    assert response["client_state"]["study_context"]["project_profile"] == "agricultural_production"


def test_farm_account_explanation_shortcut_preserves_simulator_values():
    response = _agent().answer(
        "Explique le compte d’exploitation agricole et la rentabilité de cette parcelle.",
        study_context=_farm_context("explanation"),
    )

    assert response.get("client_state", {}).get("study_context", {}).get("project_profile") == "agricultural_production", response
    assert (
        response.get("client_state", {})
        .get("study_context", {})
        .get("budget_and_assumptions", {})
        .get("shortcut_mode")
        == "explanation"
    ), response
    assert response.get("entities", {}).get("study_project_profile") == "agricultural_production", response
    assert response["intent"] == "farm_account_explanation"
    assert "66400 XAF" in response["reply"]
    assert "600000 XAF" in response["reply"]
    assert "DSCR n'est pas calculable" in response["reply"]
    assert "203.3 XAF/kg" in response["reply"]


def test_explicit_farm_shortcut_context_survives_client_state_extraction():
    context = _farm_context("explanation")
    state = extract_client_state(
        [],
        "Explique le compte d’exploitation agricole et la rentabilité de cette parcelle.",
        provider=_agent().provider,
        previous_context=context,
    )

    assert state["study_context"]["project_profile"] == "agricultural_production"
    assert (
        state["study_context"]["budget_and_assumptions"]["shortcut_mode"]
        == "explanation"
    )
