"""Dossier de décision (PDF) — investissement commercial et exploitation agricole, FR / EN.

Le verdict reprend la logique de l'application (résultat central, scénario prudent, marge de
sécurité) pour que le PDF dise la même chose que l'écran. Chaque texte est écrit dans les deux
langues ; une seule langue par document. Les montants sont en FCFA (XAF) avec une équivalence
EUR datée (parité fixe officielle) et USD uniquement si un taux daté est configuré.
"""
from __future__ import annotations

import os
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path
from typing import Any, Optional

from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import cm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas as rl_canvas
from reportlab.platypus import KeepTogether, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

DOSSIER_VERSION = "1.0"
XAF_PER_EUR = 655.957  # parité fixe officielle FCFA/EUR (en vigueur depuis 1999)
PEG_DATE = "1999-01-01"

_FONT_CACHE: dict[str, str] = {}


def _register_fonts() -> tuple[str, str]:
    """Police Unicode (accents, signes monétaires) ; repli Vera livrée avec reportlab, puis Helvetica."""
    if "regular" in _FONT_CACHE:
        return _FONT_CACHE["regular"], _FONT_CACHE["bold"]
    import reportlab

    rl_fonts = Path(reportlab.__file__).parent / "fonts"
    candidates = [
        (Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"), Path("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf")),
        (rl_fonts / "Vera.ttf", rl_fonts / "VeraBd.ttf"),
    ]
    for reg, bold in candidates:
        if reg.exists() and bold.exists():
            try:
                pdfmetrics.registerFont(TTFont("FDSans", str(reg)))
                pdfmetrics.registerFont(TTFont("FDSans-Bold", str(bold)))
                _FONT_CACHE.update(regular="FDSans", bold="FDSans-Bold")
                return "FDSans", "FDSans-Bold"
            except Exception:  # police illisible : on essaie la suivante
                continue
    _FONT_CACHE.update(regular="Helvetica", bold="Helvetica-Bold")
    return "Helvetica", "Helvetica-Bold"


def _n(v: Any) -> Optional[float]:
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def fmt_xaf(v: float, lang: str = "fr") -> str:
    """12345 -> « 12 345 FCFA » (FR) / « 12,345 XAF » (EN). Signe moins typographique."""
    s = f"{abs(round(v)):,}"
    s = s.replace(",", " " if lang == "fr" else ",")
    sign = "−" if v < 0 else ""
    return f"{sign}{s} FCFA" if lang == "fr" else f"{sign}{s} XAF"


def fx_note(amount_xaf: Optional[float], lang: str) -> str:
    """Équivalence indicative : EUR (parité fixe) et USD seulement si USD_XAF_RATE est configuré avec une date."""
    if amount_xaf is None:
        return ""
    eur = amount_xaf / XAF_PER_EUR
    eur_txt = f"{eur:,.0f}".replace(",", " " if lang == "fr" else ",")
    parts = [f"≈ {eur_txt} EUR ({'parité fixe' if lang == 'fr' else 'fixed peg'} 1 EUR = {XAF_PER_EUR} XAF)"]
    rate = os.getenv("USD_XAF_RATE", "").strip()
    rate_date = os.getenv("USD_XAF_RATE_DATE", "").strip()
    try:
        usd_rate = float(rate)
    except ValueError:
        usd_rate = 0.0
    if usd_rate > 0 and rate_date:
        usd = amount_xaf / usd_rate
        usd_txt = f"{usd:,.0f}".replace(",", " " if lang == "fr" else ",")
        parts.append(f"≈ {usd_txt} USD ({'taux' if lang == 'fr' else 'rate'} 1 USD = {usd_rate:g} XAF, {rate_date})")
    return " ; ".join(parts) if lang == "fr" else "; ".join(parts)


def _t(lang: str, fr: str, en: str) -> str:
    return fr if lang == "fr" else en


# ---------------------------------------------------------------------------
# Verdict (même logique que decision_summary.dart)
# ---------------------------------------------------------------------------

def campaign_verdict(rec: dict[str, Any], lang: str) -> Optional[dict[str, Any]]:
    scs = [s for s in (rec.get("scenarios") or []) if isinstance(s, dict)]
    if len(scs) < 2:
        return None
    prudent, central = scs[0], scs[1]
    be = _n(rec.get("breakeven_price_xaf_kg"))
    c_px, p_px = _n(central.get("sell_price_xaf_kg")), _n(prudent.get("sell_price_xaf_kg"))
    c_net, p_net = _n(central.get("net_profit_xaf")), _n(prudent.get("net_profit_xaf"))
    invested, mape = _n(rec.get("invested_xaf")), _n(rec.get("historical_mape_pct"))
    if be is None or c_px is None or c_net is None or p_net is None:
        return None
    margin = (c_px - be) / c_px * 100 if c_px > 0 else 0.0
    facts = [
        (_t(lang, "Prix de vente minimal pour ne pas perdre", "Minimum selling price to avoid a loss"), f"{round(be)} F/kg"),
        (_t(lang, "Marge de sécurité (scénario central)", "Safety margin (central scenario)"),
         _t(lang, f"{margin:.0f} % de baisse de prix possible", f"{margin:.0f} % price drop absorbable")),
    ]
    if invested is not None:
        facts.append((_t(lang, "Capital engagé", "Capital committed"), fmt_xaf(invested, lang)))
    facts.append((
        _t(lang, "Si le marché reste au plancher historique", "If the market stays at the historical floor"),
        _t(lang, f"gain {fmt_xaf(p_net, lang)}", f"gain {fmt_xaf(p_net, lang)}") if p_net >= 0
        else _t(lang, f"perte {fmt_xaf(abs(p_net), lang)}", f"loss {fmt_xaf(abs(p_net), lang)}"),
    ))
    risks: list[str] = []
    if mape is not None and c_net > 0 and margin < mape:
        risks.append(_t(
            lang,
            f"Votre marge de sécurité ({margin:.0f} %) est inférieure à l’erreur habituelle de la prévision ({mape:.0f} %) : un écart ordinaire peut effacer le gain.",
            f"Your safety margin ({margin:.0f} %) is below the usual forecast error ({mape:.0f} %): an ordinary deviation can wipe out the gain.",
        ))
    if rec.get("used_national_fallback"):
        risks.append(_t(lang, "Les prix ne viennent pas de votre province : le prix réel d’achat ou de vente peut différer.",
                        "Prices do not come from your province: the actual purchase or selling price may differ."))
    if rec.get("timing_signal") == "pic_eleve":
        risks.append(_t(lang, "Vous achetez à un niveau de prix historiquement élevé.", "You are buying at a historically high price level."))
    checks = [
        _t(lang, "Demandez le prix du jour à 2 ou 3 vendeurs avant d’acheter.", "Ask 2 or 3 sellers for today’s price before buying."),
        _t(lang, "Confirmez le coût réel du transport, du stockage et des pertes.", "Confirm the real cost of transport, storage and losses."),
        _t(lang, "Assurez-vous d’avoir un acheteur à la date de sortie prévue.", "Make sure you have a buyer at the planned exit date."),
    ]
    if c_net <= 0:
        level, title = "negative", _t(lang, "Pas rentable avec ces hypothèses", "Not profitable with these assumptions")
        headline = _t(lang, f"Même dans le scénario central, vous perdez {fmt_xaf(abs(c_net), lang)}. Changez de produit, de période ou de capital avant d’engager de l’argent.",
                      f"Even in the central scenario you lose {fmt_xaf(abs(c_net), lang)}. Change product, period or capital before committing money.")
    elif p_net >= 0:
        level, title = "solid", _t(lang, "Résiste à un marché défavorable", "Holds up in an unfavorable market")
        headline = _t(lang, f"Gain central {fmt_xaf(c_net, lang)}, et vos coûts restent couverts même au prix plancher observé.",
                      f"Central gain {fmt_xaf(c_net, lang)}, and your costs stay covered even at the observed floor price.")
    else:
        level, title = "fragile", _t(lang, "Rentable seulement si le prix se maintient", "Profitable only if the price holds")
        headline = _t(lang, f"Gain central {fmt_xaf(c_net, lang)}, mais perte de {fmt_xaf(abs(p_net), lang)} si le prix retombe à {round(p_px) if p_px is not None else '—'} F/kg. N’engagez que ce que vous pouvez perdre.",
                      f"Central gain {fmt_xaf(c_net, lang)}, but a loss of {fmt_xaf(abs(p_net), lang)} if the price falls back to {round(p_px) if p_px is not None else '—'} F/kg. Commit only what you can afford to lose.")
    return {"level": level, "title": title, "headline": headline, "facts": facts, "risks": risks, "checks": checks}


_OPEX_LABELS_EN = {
    "Semences": "Seeds", "Engrais & intrants": "Fertilizer & inputs", "Main-d'œuvre": "Labor",
    "Préparation sol & irrigation": "Land preparation & irrigation", "Récolte & sacs": "Harvest & bags", "Autres frais": "Other costs",
}


def farm_verdict(res: dict[str, Any], lang: str) -> Optional[dict[str, Any]]:
    opex = _n(res.get("opex_total_xaf")) or 0.0
    if opex <= 0:
        return {
            "level": "incomplete", "title": _t(lang, "Coûts à compléter", "Costs to complete"),
            "headline": _t(lang, "Aucune charge n’est saisie : le résultat affiché est trop optimiste pour décider. Renseignez semences, engrais, main-d’œuvre et transport.",
                           "No cost is entered: the displayed result is too optimistic to decide on. Enter seeds, fertilizer, labor and transport."),
            "facts": [], "risks": [], "checks": [],
        }
    scs = [s for s in (res.get("scenarios") or []) if isinstance(s, dict)]
    if not scs:
        return None
    ordered = sorted(scs, key=lambda s: _n(s.get("farmgate_price_xaf_kg")) or 0)
    low, central = ordered[0], (scs[1] if len(scs) > 1 else ordered[0])
    low_net, c_net = _n(low.get("net_profit_after_capex_xaf")), _n(central.get("net_profit_after_capex_xaf"))
    c_px, be = _n(central.get("farmgate_price_xaf_kg")), _n(res.get("breakeven_price_opex_xaf_kg"))
    y, be_y, dscr = _n(res.get("yield_kg_ha")), _n(res.get("breakeven_yield_kg_ha")), _n(central.get("dscr"))
    if low_net is None or c_net is None:
        return None
    facts: list[tuple[str, str]] = []
    if be is not None and c_px and c_px > 0:
        facts.append((_t(lang, "Prix minimal pour couvrir les charges", "Minimum price to cover costs"), f"{round(be)} F/kg"))
        facts.append((_t(lang, "Baisse de prix supportable", "Absorbable price drop"), f"{(c_px - be) / c_px * 100:.0f} %"))
    if y and be_y is not None and y > 0:
        facts.append((_t(lang, "Baisse de rendement supportable", "Absorbable yield drop"), f"{(y - be_y) / y * 100:.0f} %"))
    if dscr is not None:
        facts.append((_t(lang, "Capacité de remboursement (DSCR)", "Repayment capacity (DSCR)"), f"{dscr:.2f}"))
    risks: list[str] = []
    if dscr is not None and dscr < 1.2:
        risks.append(_t(lang, "Le revenu couvre mal les échéances de prêt (DSCR sous 1,2) : les banques le jugent risqué.",
                        "Revenue covers loan repayments poorly (DSCR below 1.2): banks consider this risky."))
    if y and be_y is not None and y > 0 and (y - be_y) / y < 0.15:
        risks.append(_t(lang, "Une mauvaise saison (pluies, ravageurs) fait basculer le résultat : le rendement est proche du seuil de perte.",
                        "A bad season (rain, pests) tips the result: the yield is close to the loss threshold."))
    breakdown = sorted([b for b in (res.get("opex_breakdown") or []) if isinstance(b, dict)], key=lambda b: _n(b.get("total_xaf")) or 0, reverse=True)
    if breakdown:
        top = breakdown[0]
        share = (_n(top.get("total_xaf")) or 0) / opex * 100
        if share >= 40:
            name = str(top.get("category"))
            name = name if lang == "fr" else _OPEX_LABELS_EN.get(name, name)
            risks.append(_t(lang, f"{name} représente {share:.0f} % des charges : c’est le poste à négocier ou à surveiller en premier.",
                            f"{name} represents {share:.0f} % of costs: it is the item to negotiate or watch first."))
    checks = [
        _t(lang, "Comparez vos coûts aux devis réels des fournisseurs de votre zone.", "Compare your costs with real quotes from suppliers in your area."),
        _t(lang, "Vérifiez le prix bord-champ auprès d’acheteurs locaux avant la récolte.", "Check the farm-gate price with local buyers before harvest."),
        _t(lang, "Prévoyez de quoi tenir jusqu’à la vente (trésorerie), pas seulement le résultat final.", "Plan enough cash to last until the sale, not just the final result."),
    ]
    if c_net <= 0:
        level, title = "negative", _t(lang, "Perte probable avec ces hypothèses", "Likely loss with these assumptions")
        headline = _t(lang, f"Le scénario central donne {fmt_xaf(c_net, lang)}. Revoyez les coûts, la surface ou la culture avant d’investir.",
                      f"The central scenario gives {fmt_xaf(c_net, lang)}. Review costs, area or crop before investing.")
    elif low_net >= 0:
        level, title = "solid", _t(lang, "Résiste aux trois scénarios de prix", "Holds up in all three price scenarios")
        headline = _t(lang, f"Résultat central {fmt_xaf(c_net, lang)} ; toujours positif au prix bas ({fmt_xaf(low_net, lang)}).",
                      f"Central result {fmt_xaf(c_net, lang)}; still positive at the low price ({fmt_xaf(low_net, lang)}).")
    else:
        level, title = "fragile", _t(lang, "Rentable, mais fragile si le prix baisse", "Profitable, but fragile if the price falls")
        headline = _t(lang, f"Résultat central {fmt_xaf(c_net, lang)} ; perte de {fmt_xaf(abs(low_net), lang)} au scénario bas. Sécurisez la vente (contrat, stockage) avant de dépenser.",
                      f"Central result {fmt_xaf(c_net, lang)}; loss of {fmt_xaf(abs(low_net), lang)} in the low scenario. Secure the sale (contract, storage) before spending.")
    return {"level": level, "title": title, "headline": headline, "facts": facts, "risks": risks, "checks": checks}


_SCENARIO_LABELS = {
    "prudent_floor": ("Scénario prudent (plancher 2024–2026)", "Prudent scenario (2024–2026 floor)"),
    "central_horizon": ("Scénario central", "Central scenario"),
    "peak_soudure": ("Scénario pic de soudure historique", "Historical lean-season peak scenario"),
    "stress_floor": ("Scénario prudent (prix bas historique ou prévision)", "Prudent scenario (historical low or forecast)"),
    "central_ml": ("Scénario central (prévision ML t+1)", "Central scenario (ML forecast t+1)"),
    "storage_median": ("Médiane historique (stockage)", "Historical median (storage)"),
}


def _scenario_label(s: dict[str, Any], lang: str) -> str:
    pair = _SCENARIO_LABELS.get(str(s.get("id")))
    if not pair:
        return str(s.get("label") or "—")
    label = pair[0] if lang == "fr" else pair[1]
    return label


_LEVEL_COLORS = {
    "solid": ("#ECFDF5", "#10B981", "#065F46"),
    "fragile": ("#FFFBEB", "#F59E0B", "#92400E"),
    "negative": ("#FEF2F2", "#EF4444", "#991B1B"),
    "incomplete": ("#EFF6FF", "#3B82F6", "#1E40AF"),
}


class _NumberedCanvas(rl_canvas.Canvas):
    """Canvas à deux passes : « Page X sur Y » nécessite le total de pages."""

    footer_left = ""
    footer_page = "Page {n} / {total}"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._saved: list[dict] = []

    def showPage(self):
        self._saved.append(dict(self.__dict__))
        self._startPage()

    def save(self):
        total = len(self._saved)
        for state in self._saved:
            self.__dict__.update(state)
            self._draw_footer(total)
            super().showPage()
        super().save()

    def _draw_footer(self, total: int):
        reg, _ = _register_fonts()
        self.setFont(reg, 7.5)
        self.setFillColor(colors.HexColor("#64748B"))
        self.drawString(1.6 * cm, 1.0 * cm, self.footer_left)
        self.drawRightString(A4[0] - 1.6 * cm, 1.0 * cm, self.footer_page.format(n=self._pageNumber, total=total))


def _para(text: str, style: ParagraphStyle) -> Paragraph:
    safe = str(text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    return Paragraph(safe, style)


def render_decision_dossier_pdf(
    *,
    kind: str,
    inputs: dict[str, Any],
    result: dict[str, Any],
    lang: str = "fr",
    generated_at: Optional[datetime] = None,
    author: str = "",
) -> bytes:
    """Construit le Dossier de décision. `kind` : « campaign » (résultat = recommended_plan) ou « farm »."""
    lang = "en" if lang == "en" else "fr"
    reg, bold = _register_fonts()
    now = generated_at or datetime.now(timezone.utc)
    verdict = campaign_verdict(result, lang) if kind == "campaign" else farm_verdict(result, lang)
    styles = getSampleStyleSheet()
    base = ParagraphStyle("b", parent=styles["Normal"], fontName=reg, fontSize=9, leading=12.5, textColor=colors.HexColor("#1E293B"))
    small = ParagraphStyle("s", parent=base, fontSize=7.8, leading=10.5, textColor=colors.HexColor("#475569"))
    cell = ParagraphStyle("c", parent=base, fontSize=8.4, leading=11)
    cellb = ParagraphStyle("cb", parent=cell, fontName=bold)
    h1 = ParagraphStyle("h1", parent=base, fontName=bold, fontSize=16, leading=20, textColor=colors.HexColor("#0F172A"))
    h2 = ParagraphStyle("h2", parent=base, fontName=bold, fontSize=11, leading=14, textColor=colors.HexColor("#0369A1"), spaceBefore=10, spaceAfter=4)

    def table(rows: list[list[Any]], widths: list[float], header: bool = True) -> Table:
        data = [[_para(c, cellb if (header and i == 0) else cell) if not isinstance(c, Paragraph) else c for c in r] for i, r in enumerate(rows)]
        t = Table(data, colWidths=widths, repeatRows=1 if header else 0)
        cmds: list[Any] = [
            ("GRID", (0, 0), (-1, -1), 0.4, colors.HexColor("#CBD5E1")),
            ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
            ("TOPPADDING", (0, 0), (-1, -1), 4), ("BOTTOMPADDING", (0, 0), (-1, -1), 4),
        ]
        if header:
            cmds.append(("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#F0F9FF")))
        t.setStyle(TableStyle(cmds))
        return t

    kind_title = _t(lang, "Investissement commercial (achat → stockage → revente)", "Commercial investment (buy → store → resell)") if kind == "campaign" \
        else _t(lang, "Compte d’exploitation agricole", "Farm operating account")
    product = str(result.get("label_fr") or result.get("commodity_std") or "") if lang == "fr" else str(result.get("commodity_std") or result.get("label_fr") or "")
    place = str(result.get("origin_province") or result.get("province") or inputs.get("province") or inputs.get("origin_province") or "")
    title = _t(lang, "Dossier de décision", "Decision dossier")

    story: list[Any] = [
        _para(title, h1),
        _para(f"{kind_title} — {product}{' · ' + place if place else ''}", base),
        _para(_t(lang, f"Généré le {now:%Y-%m-%d %H:%M} UTC · Version du dossier {DOSSIER_VERSION}", f"Generated on {now:%Y-%m-%d %H:%M} UTC · Dossier version {DOSSIER_VERSION}")
              + (f" · {author}" if author else ""), small),
        Spacer(1, 0.3 * cm),
    ]

    # --- 1. Verdict ---
    story.append(_para(_t(lang, "1. Verdict", "1. Verdict"), h2))
    if verdict:
        bg, border, fg = _LEVEL_COLORS[verdict["level"]]
        box = Table(
            [[Paragraph(f'<font color="{fg}"><b>{_esc(verdict["title"])}</b></font>', ParagraphStyle("vt", parent=base, fontName=bold, fontSize=12, leading=15))],
             [_para(verdict["headline"], base)]],
            colWidths=[17.8 * cm],
        )
        box.setStyle(TableStyle([("BACKGROUND", (0, 0), (-1, -1), colors.HexColor(bg)), ("BOX", (0, 0), (-1, -1), 0.8, colors.HexColor(border)),
                                 ("LEFTPADDING", (0, 0), (-1, -1), 10), ("RIGHTPADDING", (0, 0), (-1, -1), 10),
                                 ("TOPPADDING", (0, 0), (-1, -1), 6), ("BOTTOMPADDING", (0, 0), (-1, -1), 6)]))
        story.append(box)
        if verdict["facts"]:
            story.append(Spacer(1, 0.2 * cm))
            story.append(table([[_t(lang, "Repère", "Indicator"), _t(lang, "Valeur", "Value")], *[[k, v] for k, v in verdict["facts"]]], [9.8 * cm, 8.0 * cm]))
    else:
        story.append(_para(_t(lang, "Données insuffisantes pour formuler un verdict.", "Insufficient data to issue a verdict."), base))

    # --- 2. Scénarios ---
    story.append(_para(_t(lang, "2. Scénarios chiffrés", "2. Scenario figures"), h2))
    scs = [s for s in (result.get("scenarios") or []) if isinstance(s, dict)]
    if kind == "campaign":
        rows = [[_t(lang, "Scénario", "Scenario"), _t(lang, "Prix de vente", "Selling price"), _t(lang, "Revenu brut", "Gross revenue"),
                 _t(lang, "Résultat net", "Net result"), "ROI", _t(lang, "ROI annualisé", "Annualized ROI")]]
        for s in scs:
            rows.append([_scenario_label(s, lang), f"{_n(s.get('sell_price_xaf_kg')) or 0:.0f} F/kg", fmt_xaf(_n(s.get("gross_revenue_xaf")) or 0, lang),
                         fmt_xaf(_n(s.get("net_profit_xaf")) or 0, lang), f"{_n(s.get('roi_pct')) or 0:.1f} %", f"{_n(s.get('annualized_roi_pct')) or 0:.0f} %"])
        story.append(table(rows, [4.6 * cm, 2.3 * cm, 3.1 * cm, 3.1 * cm, 1.6 * cm, 3.1 * cm]))
    else:
        rows = [[_t(lang, "Scénario", "Scenario"), _t(lang, "Prix marché", "Market price"), _t(lang, "Prix bord-champ", "Farm-gate price"),
                 _t(lang, "Revenu brut", "Gross revenue"), _t(lang, "Résultat net", "Net result"), "DSCR"]]
        for s in scs:
            d = _n(s.get("dscr"))
            rows.append([_scenario_label(s, lang), f"{_n(s.get('market_price_xaf_kg')) or 0:.0f} F/kg", f"{_n(s.get('farmgate_price_xaf_kg')) or 0:.0f} F/kg",
                         fmt_xaf(_n(s.get("gross_revenue_xaf")) or 0, lang), fmt_xaf(_n(s.get("net_profit_after_capex_xaf")) or 0, lang), f"{d:.2f}" if d is not None else "—"])
        story.append(table(rows, [4.6 * cm, 2.3 * cm, 2.6 * cm, 3.0 * cm, 3.4 * cm, 1.9 * cm]))
    central = scs[1] if len(scs) > 1 else (scs[0] if scs else {})
    central_net = _n(central.get("net_profit_xaf")) if kind == "campaign" else _n(central.get("net_profit_after_capex_xaf"))
    invested = _n(result.get("invested_xaf")) if kind == "campaign" else _n(result.get("total_investment_xaf"))
    story.append(Spacer(1, 0.15 * cm))
    for label, amount in ((_t(lang, "Capital engagé", "Capital committed"), invested), (_t(lang, "Résultat central", "Central result"), central_net)):
        if amount is not None:
            story.append(_para(f"{label}{' :' if lang == 'fr' else ':'} {fmt_xaf(amount, lang)} — {fx_note(amount, lang)}", small))

    # --- 3. Hypothèses ---
    story.append(_para(_t(lang, "3. Hypothèses saisies", "3. Entered assumptions"), h2))
    arows = [[_t(lang, "Paramètre", "Parameter"), _t(lang, "Valeur", "Value"), _t(lang, "Origine", "Origin")]]
    user_in, calc = _t(lang, "Saisi par l’utilisateur", "Entered by the user"), _t(lang, "Calculé / données de marché", "Computed / market data")
    if kind == "campaign":
        arows += [
            [_t(lang, "Capital", "Capital"), fmt_xaf(_n(inputs.get("capital_xaf")) or 0, lang), user_in],
            [_t(lang, "Durée de stockage", "Holding period"), _t(lang, f"{result.get('holding_months', inputs.get('holding_months', '—'))} mois", f"{result.get('holding_months', inputs.get('holding_months', '—'))} months"), user_in],
            [_t(lang, "Prix d’achat", "Purchase price"), f"{result.get('buy_price_xaf_kg', '—')} F/kg", calc],
            [_t(lang, "Sacs achetés", "Bags bought"), f"{result.get('bags_count', '—')} × {result.get('bag_weight_kg', '—')} kg", calc],
            [_t(lang, "Point mort", "Break-even"), f"{result.get('breakeven_price_xaf_kg', '—')} F/kg", calc],
        ]
        for key, fr, en in (("transport_per_bag_xaf", "Transport par sac", "Transport per bag"), ("storage_per_bag_month_xaf", "Stockage par sac et par mois", "Storage per bag per month"),
                            ("bag_cost_xaf", "Coût du sac", "Bag cost"), ("loss_pct", "Pertes (%)", "Losses (%)")):
            if inputs.get(key) is not None:
                arows.append([_t(lang, fr, en), str(inputs.get(key)), user_in])
    else:
        arows += [
            [_t(lang, "Surface", "Area"), f"{result.get('area_hectares', '—')} ha", user_in],
            [_t(lang, "Rendement", "Yield"), f"{result.get('yield_kg_ha', '—')} kg/ha", _t(lang, "Saisi" if result.get("yield_source_type") == "user_input" else "Proxy national (à confirmer)", "Entered" if result.get("yield_source_type") == "user_input" else "National proxy (to confirm)")],
            [_t(lang, "Décote bord-champ", "Farm-gate discount"), f"{result.get('farmgate_discount_pct', '—')} %", user_in],
            [_t(lang, "Charges totales", "Total costs"), fmt_xaf(_n(result.get("opex_total_xaf")) or 0, lang), user_in],
            [_t(lang, "Investissement (CAPEX)", "Investment (CAPEX)"), fmt_xaf(_n(result.get("capex_total_xaf")) or 0, lang), user_in],
            [_t(lang, "Prêt / taux", "Loan / rate"), f"{fmt_xaf(_n(result.get('loan_amount_xaf')) or 0, lang)} / {result.get('interest_rate_pct', 0)} %", user_in],
        ]
        for b in result.get("opex_breakdown") or []:
            name = str(b.get("category"))
            arows.append([name if lang == "fr" else _OPEX_LABELS_EN.get(name, name), fmt_xaf(_n(b.get("total_xaf")) or 0, lang), user_in])
    story.append(table(arows, [6.4 * cm, 6.4 * cm, 5.0 * cm]))

    # --- 4. Risques & vérifications ---
    if verdict and (verdict["risks"] or verdict["checks"]):
        story.append(_para(_t(lang, "4. Ce qui peut faire basculer la décision", "4. What could tip the decision"), h2))
        for r in verdict["risks"]:
            story.append(_para("• " + r, base))
        story.append(_para(_t(lang, "À vérifier avant d’engager de l’argent", "To check before committing money"), ParagraphStyle("hh", parent=base, fontName=bold, spaceBefore=6)))
        for c in verdict["checks"]:
            story.append(_para("☐ " + c, base))

    # --- 5. Données & limites ---
    story.append(_para(_t(lang, "5. Données, sources et limites", "5. Data, sources and limits"), h2))
    sources = result.get("sources")
    if isinstance(sources, list):
        sources_txt = ", ".join(str(s) for s in sources)
    else:
        sources_txt = str(sources or "WFP / FEWS NET")
    license_txt = result.get("license") or inputs.get("license") or "CC BY-IGO 3.0 / CC BY 4.0 (FreeData.td)"
    scope = result.get("data_scope") or result.get("history_data_scope") or "—"
    story.append(_para(_t(lang, f"Sources : {sources_txt}. Portée des données : {scope}. Licence : {license_txt}.",
                          f"Sources: {sources_txt}. Data scope: {scope}. License: {license_txt}."), small))
    story.append(_para(_t(lang,
        "Montants en FCFA (XAF). Les équivalences en EUR utilisent la parité fixe officielle (1 EUR = 655,957 XAF) ; l’équivalence USD n’est affichée que si un taux daté est configuré. Les prix prévus sont des estimations statistiques, pas des garanties.",
        "Amounts in XAF (CFA franc). EUR equivalents use the official fixed peg (1 EUR = 655.957 XAF); a USD equivalent is shown only when a dated rate is configured. Forecast prices are statistical estimates, not guarantees."), small))
    story.append(_para(_t(lang,
        "Ce dossier est une aide à la décision. Il ne constitue ni un conseil financier, ni une décision de crédit, ni une promesse de rendement. Il ne remplace pas les devis et vérifications sur le terrain.",
        "This dossier is a decision aid. It is not financial advice, a credit decision or a promise of return. It does not replace quotes and field checks."), small))

    buf = BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, leftMargin=1.6 * cm, rightMargin=1.6 * cm, topMargin=1.5 * cm, bottomMargin=1.7 * cm,
                            title=f"{title} — FreeData.AI", author="FreeData.AI", lang=lang)
    footer_left = f"FreeData.AI · {title} v{DOSSIER_VERSION} · {now:%Y-%m-%d}"
    page_fmt = _t(lang, "Page {n} sur {total}", "Page {n} of {total}")

    class _Canvas(_NumberedCanvas):
        pass

    _Canvas.footer_left = footer_left
    _Canvas.footer_page = page_fmt
    doc.build(story, canvasmaker=_Canvas)
    return buf.getvalue()


def _esc(text: str) -> str:
    return str(text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
