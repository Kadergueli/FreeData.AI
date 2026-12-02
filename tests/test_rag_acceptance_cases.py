"""Schema checks for the versioned RAG and AI-shortcut acceptance corpus."""
import json
from pathlib import Path


FIXTURE = Path(__file__).parent / "fixtures" / "rag_acceptance_cases.json"


def test_rag_acceptance_corpus_has_unique_ids_and_required_fields():
    payload = json.loads(FIXTURE.read_text(encoding="utf-8"))

    assert payload["version"]
    cases = payload["cases"]
    assert len(cases) >= 15
    assert len({case["id"] for case in cases}) == len(cases)

    required = {"id", "area", "language", "query", "expected", "checks"}
    for case in cases:
        assert required <= case.keys()
        assert case["language"] in {"fr", "en"}
        assert case["query"].strip()
        assert case["expected"].strip()
        assert case["checks"]


def test_rag_acceptance_corpus_covers_shortcuts_privacy_and_degraded_retrieval():
    payload = json.loads(FIXTURE.read_text(encoding="utf-8"))
    areas = {case["area"] for case in payload["cases"]}
    checks = {check for case in payload["cases"] for check in case["checks"]}

    assert {"public_rag", "private_rag", "shortcut_explain", "business_plan"} <= areas
    assert {"privacy", "degraded", "abstention", "security", "intent_routing"} <= areas
    assert {
        "numeric_invariance",
        "loan_status_distinction",
        "dscr_guard",
        "owner_isolation",
        "citation_grounding",
        "fallback_behavior",
        "intent_classification",
    } <= checks
