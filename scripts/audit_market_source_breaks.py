"""Read-only audit of synchronized WFP price breaks and source-batch metadata.

Requires SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the local environment.
The service-role key is used only for SELECT requests in this script; no write endpoint
or mutation is called. Never run this script in a deployed service.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import pandas as pd
import requests

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from src.config import settings  # noqa: E402

PRODUCTS = [
    "Fish (dry) retail price (WFP)",
    "Sweet potatoes retail price (WFP)",
    "Tomatoes (dried) retail price (WFP)",
]
COLUMNS = (
    "id,source_api,date_reference,indicateur,region,unite,valeur,"
    "date_publication,licence,score_qualite,notes_publiques"
)


def fetch_wfp_rows() -> pd.DataFrame:
    """Fetch only the selected WFP indicators, with stable keyset pagination."""
    if not settings.supabase_url:
        raise RuntimeError("SUPABASE_URL absent.")
    if not settings.supabase_service_key:
        raise RuntimeError(
            "SUPABASE_SERVICE_ROLE_KEY absent. This local audit requires the "
            "explicit service-role key because the anon role cannot read table_public."
        )

    key = settings.supabase_service_key
    headers = {
        "apikey": key,
        "Authorization": f"Bearer {key}",
        "Accept": "application/json",
    }
    rows: list[dict] = []
    last_id = 0
    endpoint = f"{settings.supabase_url.rstrip('/')}/rest/v1/table_public"
    indicator_filter = 'in.(' + ",".join(f'"{name}"' for name in PRODUCTS) + ")"

    while True:
        params = [
            ("select", COLUMNS),
            ("source_api", "eq.WFP"),
            ("indicateur", indicator_filter),
            ("date_reference", "gte.2024-01-01"),
            ("id", f"gt.{last_id}"),
            ("order", "id.asc"),
            ("limit", "1000"),
        ]
        response = requests.get(endpoint, headers=headers, params=params, timeout=30)
        response.raise_for_status()
        batch = response.json()
        if not batch:
            break
        rows.extend(batch)
        last_id = int(batch[-1]["id"])
        if len(batch) < 1000:
            break

    return pd.DataFrame(rows)


def build_report(raw: pd.DataFrame) -> dict:
    if raw.empty:
        return {"status": "insufficient_data", "rows": 0}

    df = raw.copy()
    df["date_reference"] = pd.to_datetime(df["date_reference"], errors="coerce")
    df["date_publication"] = pd.to_datetime(df["date_publication"], errors="coerce")
    df["value"] = pd.to_numeric(df["valeur"], errors="coerce")
    df["quality"] = pd.to_numeric(df["score_qualite"], errors="coerce")
    df["month"] = df["date_reference"].dt.to_period("M").astype(str)
    df["is_flagged"] = df["notes_publiques"].fillna("").str.contains(
        "OUTLIER", case=False
    )
    df = df.dropna(subset=["month", "value", "region"])

    # Collapse duplicate rows only for the diagnostic comparison; source rows remain untouched.
    series = (
        df.groupby(["indicateur", "region", "month"], as_index=False)
        .agg(
            value=("value", "median"),
            raw_rows=("id", "count"),
            flagged_rows=("is_flagged", "sum"),
            unit=("unite", "first"),
        )
    )
    previous = series[["indicateur", "region", "month", "value"]].copy()
    previous["month"] = (
        pd.PeriodIndex(previous["month"], freq="M") + 1
    ).astype(str)
    previous = previous.rename(columns={"value": "previous_value"})
    paired = series.merge(
        previous, on=["indicateur", "region", "month"], how="inner"
    )
    paired = paired[paired["previous_value"] > 0].copy()
    paired["ratio"] = paired["value"] / paired["previous_value"]

    move_rows = []
    for (indicator, month), group in paired.groupby(["indicateur", "month"]):
        ratios = group["ratio"]
        move_rows.append(
            {
                "indicator": indicator,
                "month": month,
                "matched_markets": int(len(group)),
                "median_ratio": round(float(ratios.median()), 4),
                "markets_up_50pct": int((ratios >= 1.5).sum()),
                "share_up_50pct_pct": round(float((ratios >= 1.5).mean() * 100), 1),
                "markets_down_33pct": int((ratios <= 0.67).sum()),
                "share_down_33pct_pct": round(float((ratios <= 0.67).mean() * 100), 1),
            }
        )

    moves = pd.DataFrame(move_rows)
    if not moves.empty:
        moves["possible_synchronized_break"] = (
            (moves["matched_markets"] >= 20)
            & (
                ((moves["median_ratio"] >= 1.5) & (moves["share_up_50pct_pct"] >= 80))
                | ((moves["median_ratio"] <= 0.67) & (moves["share_down_33pct_pct"] >= 80))
            )
        )
        moves = moves.sort_values(
            ["possible_synchronized_break", "indicator", "month"],
            ascending=[False, True, True],
        )

    batch_rows = []
    for (indicator, month, unit), group in df.groupby(
        ["indicateur", "month", "unite"], dropna=False
    ):
        publications = sorted(
            value.isoformat()
            for value in group["date_publication"].dropna().drop_duplicates()
        )
        licenses = sorted(
            str(value) for value in group["licence"].dropna().drop_duplicates()
        )
        batch_rows.append(
            {
                "indicator": indicator,
                "month": month,
                "unit": str(unit),
                "rows": int(len(group)),
                "markets": int(group["region"].nunique()),
                "flagged_rows": int(group["is_flagged"].sum()),
                "quality_min": (
                    round(float(group["quality"].min()), 3)
                    if group["quality"].notna().any()
                    else None
                ),
                "quality_median": (
                    round(float(group["quality"].median()), 3)
                    if group["quality"].notna().any()
                    else None
                ),
                "publication_timestamps": publications,
                "licenses": licenses,
                "notes": sorted(
                    str(value)
                    for value in group["notes_publiques"].dropna().drop_duplicates()
                ),
            }
        )

    possible_breaks = (
        moves[moves["possible_synchronized_break"]].to_dict("records")
        if not moves.empty
        else []
    )

    # Preserve row-level provenance around each flagged transition. The "region"
    # field is the market key used by the existing matched-market calculation.
    market_month = (
        df.groupby(["indicateur", "region", "month"], as_index=False)
        .agg(median_value=("value", "median"))
    )
    market_tracks = []
    for event in possible_breaks:
        indicator = event["indicator"]
        break_month = pd.Period(event["month"], freq="M")
        previous_month = str(break_month - 1)
        follow_months = [str(break_month + offset) for offset in (1, 2)]
        before = market_month[
            (market_month["indicateur"] == indicator)
            & (market_month["month"] == previous_month)
        ]
        for market in sorted(before["region"].dropna().unique()):
            track_months = [previous_month, event["month"], *follow_months]
            track = df[
                (df["indicateur"] == indicator)
                & (df["region"] == market)
                & (df["month"].isin(track_months))
            ].copy()
            medians = market_month[
                (market_month["indicateur"] == indicator)
                & (market_month["region"] == market)
                & (market_month["month"].isin(track_months))
            ].set_index("month")["median_value"].to_dict()
            prior_value = medians.get(previous_month)
            break_value = medians.get(event["month"])
            market_change_pct = (
                round((break_value / prior_value - 1) * 100, 2)
                if prior_value is not None and prior_value > 0 and break_value is not None
                else None
            )
            for row in track.sort_values(["month", "id"]).to_dict("records"):
                market_tracks.append(
                    {
                        "indicator": indicator,
                        "market_key_region": str(market),
                        "break_month": event["month"],
                        "previous_month": previous_month,
                        "market_change_pct": market_change_pct,
                        "row_id": int(row["id"]),
                        "month": row["month"],
                        "value": float(row["value"]),
                        "unit": str(row["unite"]),
                        "date_reference": row["date_reference"].date().isoformat(),
                        "date_publication": (
                            row["date_publication"].isoformat()
                            if pd.notna(row["date_publication"])
                            else None
                        ),
                        "quality": (
                            float(row["quality"]) if pd.notna(row["quality"]) else None
                        ),
                        "is_flagged_outlier": bool(row["is_flagged"]),
                        "notes": (
                            str(row["notes_publiques"])
                            if pd.notna(row["notes_publiques"])
                            else None
                        ),
                    }
                )
    return {
        "status": "completed",
        "rows_read": int(len(df)),
        "products": PRODUCTS,
        "possible_synchronized_breaks": possible_breaks,
        "monthly_market_moves": (
            moves.to_dict("records") if not moves.empty else []
        ),
        "source_batch_metadata": batch_rows,
        "row_level_market_tracks": market_tracks,
        "interpretation": {
            "possible_synchronized_break": (
                "At least 20 matched markets, median month-over-month ratio "
                ">=1.5 with at least 80% of markets up >=50%, or median ratio "
                "<=0.67 with at least 80% down >=33%."
            ),
            "warning": (
                "A synchronized break is a review signal, not proof of bad data. "
                "Do not delete, overwrite, or automatically exclude source observations."
            ),
            "lineage_limit": (
                "The inspected table fields contain source attribution, licence, "
                "publication timestamp and notes, but no original HDX resource version/hash."
            ),
        },
        "safety": "Read-only SELECT audit. No database writes, model training, or deployment.",
    }


def main() -> int:
    try:
        raw = fetch_wfp_rows()
        report = build_report(raw)
    except Exception as exc:  # noqa: BLE001 - concise CLI failure
        print(json.dumps({"status": "error", "error": str(exc)}, ensure_ascii=False))
        return 2
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if report["status"] == "completed" else 2


if __name__ == "__main__":
    raise SystemExit(main())
