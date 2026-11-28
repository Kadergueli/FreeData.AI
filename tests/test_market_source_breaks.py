import pandas as pd

from scripts.audit_market_source_breaks import build_report


def _row(row_id: int, month: str, market: str, value: float) -> dict:
    return {
        "id": row_id,
        "source_api": "WFP",
        "date_reference": f"{month}-15",
        "indicateur": "Fish (dry) retail price (WFP)",
        "region": market,
        "unite": "XAF/KG",
        "valeur": value,
        "date_publication": "2026-10-29T00:00:00",
        "licence": "CC BY-IGO 3.0",
        "score_qualite": 1.0,
        "notes_publiques": "Source: WFP via HDX.",
    }


def test_detects_synchronized_increase_across_markets():
    rows = []
    for index in range(20):
        market = f"Market {index}"
        rows.append(_row(index + 1, "2026-03", market, 100))
        rows.append(_row(index + 21, "2026-04", market, 160))

    report = build_report(pd.DataFrame(rows))

    assert report["status"] == "completed"
    assert len(report["possible_synchronized_breaks"]) == 1
    event = report["possible_synchronized_breaks"][0]
    assert event["month"] == "2026-04"
    assert event["matched_markets"] == 20
    assert event["markets_up_50pct"] == 20
    assert len(report["row_level_market_tracks"]) == 40
    assert {row["month"] for row in report["row_level_market_tracks"]} == {"2026-03", "2026-04"}


def test_does_not_flag_when_market_breadth_is_below_threshold():
    rows = []
    for index in range(20):
        market = f"Market {index}"
        rows.append(_row(index + 1, "2026-03", market, 100))
        rows.append(
            _row(index + 21, "2026-04", market, 160 if index < 12 else 100)
        )

    report = build_report(pd.DataFrame(rows))

    assert report["status"] == "completed"
    assert report["possible_synchronized_breaks"] == []
