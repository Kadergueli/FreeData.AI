"""Traductions EN des textes générés par le moteur agro (français = langue source).

Chaque entrée vaut pour une chaîne complète. Les gabarits `{x}` capturent les
valeurs variables (nombres, noms de pôles) et les réinjectent dans la version
anglaise. Un texte sans traduction reste en français.
"""
from __future__ import annotations

import re

AGRO_EXACT: dict[str, str] = {
    "Pré-diagnostic agro-climatique de zone": "Zonal agro-climatic pre-diagnosis",
    "Couverture spatiale : indicateurs satellitaires modélisés à l'échelle du pôle régional (maille urbaine/provinciale), ne constituant pas une mesure parcellaire.": "Spatial coverage: modelled satellite indicators at regional hub scale (urban/provincial grid); not a plot-level measurement.",
    "Périmètre des variables : humidité des sols et rayonnement PAR (NASA POWER Agro), complétés par les précipitations moyennes quotidiennes et températures mensuelles (NASA POWER et Copernicus ERA5-Land). Les séries restent séparées par source ; l’évapotranspiration de référence et les prévisions météorologiques ne sont pas intégrées.": "Variable scope: soil moisture and PAR radiation (NASA POWER Agro), supplemented by mean daily precipitation and monthly temperatures (NASA POWER and Copernicus ERA5-Land). Series are kept separate by source; reference evapotranspiration and weather forecasts are not included.",
    "Indicateurs d'alerte : les seuils de déficit hydrique sont des repères statistiques indicatifs calculés par rapport à la normale mensuelle 2020–2023.": "Alert indicators: water-deficit thresholds are indicative statistical benchmarks computed against the 2020–2023 monthly normal.",
    "Portée décisionnelle : ce pré-diagnostic zonal ne se substitue ni à une analyse physico-chimique en laboratoire ni à une expertise agronomique sur site.": "Decision scope: this zonal pre-diagnosis does not replace laboratory physico-chemical analysis or on-site agronomic expertise.",
    "Humidité de la zone racinaire": "Root-zone moisture",
    "Humidité de surface du sol": "Surface soil moisture",
    "Rayonnement photosynthétiquement actif (PAR)": "Photosynthetically active radiation (PAR)",
    "Précipitations moyennes quotidiennes": "Mean daily precipitation",
    "Température moyenne": "Mean temperature",
    "Température maximale": "Maximum temperature",
    "Température minimale": "Minimum temperature",
    "Précipitations moyennes quotidiennes — Copernicus ERA5-Land": "Mean daily precipitation — Copernicus ERA5-Land",
    "Température moyenne — Copernicus ERA5-Land": "Mean temperature — Copernicus ERA5-Land",
    "Température maximale — Copernicus ERA5-Land": "Maximum temperature — Copernicus ERA5-Land",
    "Température minimale — Copernicus ERA5-Land": "Minimum temperature — Copernicus ERA5-Land",
    "Niébé (Haricot)": "Cowpea (Bean)",
    "GPS non fourni (décote minimale 8 % appliquée par défaut)": "GPS not provided (minimum 8 % discount applied by default)",
    "Faible enclavement (<= 15 km du pôle)": "Low remoteness (<= 15 km from hub)",
    "Enclavement modéré (15–50 km du pôle)": "Moderate remoteness (15–50 km from hub)",
    "Enclavement élevé (> 50 km — alerte éloignement logistique)": "High remoteness (> 50 km — logistics distance alert)",
    "Scénario Central (ML t+1)": "Central scenario (ML t+1)",
    "tolérable": "tolerable",
    "défavorable": "unfavorable",
    "adaptée": "suitable",
    "Mesuré sur terrain / laboratoire": "Measured in the field / laboratory",
    "Mesuré sur terrain / labo": "Measured in the field / lab",
    "Plafonné à 15/30 (mesures sol non fournies)": "Capped at 15/30 (soil measurements not provided)",
    "Mesures de sol laboratoire absentes : score pédologique plafonné à 15/30.": "Laboratory soil measurements missing: soil score capped at 15/30.",
    "Modéré — À sécuriser": "Moderate — Needs securing",
    "Risque élevé": "High risk",
    "National (moyenne marchés)": "National (market average)",
    "PAM-WFP (prévision FreeData.AI)": "WFP (FreeData.AI forecast)",
    "Maïs pluvial déconseillé sans irrigation d'appoint dans cette zone sahélienne": "Rainfed maize not recommended without supplemental irrigation in this Sahelian zone",
    "Maïs pluvial en zone soudano-sahélienne : variétés hâtives (85–90 jours) requises": "Rainfed maize in the Sudano-Sahelian zone: early varieties (85–90 days) required",
    "ÉVALUATION AGRONOMIQUE AVEC MESURES DE SOL DÉCLARÉES (NON VÉRIFIÉES)": "AGRONOMIC ASSESSMENT WITH DECLARED SOIL MEASUREMENTS (UNVERIFIED)",
    "PRÉ-DIAGNOSTIC AGRO-CLIMATIQUE & ÉCONOMIQUE (MAILLE SATELLITAIRE GPS)": "AGRO-CLIMATIC & ECONOMIC PRE-DIAGNOSIS (GPS SATELLITE GRID)",
    "Satellite IDW + mesures déclarées": "IDW satellite + declared measurements",
    "Modèle Satellitaire IDW": "IDW satellite model",
    "Satellite IDW + mesures de sol déclarées (non vérifiées)": "IDW satellite + declared soil measurements (unverified)",
    "Satellite IDW + mesures déclarées (non vérifiées)": "IDW satellite + declared measurements (unverified)",
    "Modèle Satellitaire IDW (Mesures labo non fournies)": "IDW satellite model (lab measurements not provided)",
    "Modèle Satellitaire Zonal (Mesures labo non fournies)": "Zonal satellite model (lab measurements not provided)",
    "NASA POWER Point (humidités) + IDW régional (PAR, anomalies et signaux marché)": "NASA POWER point (moisture) + regional IDW (PAR, anomalies and market signals)",
    "NASA POWER Point indisponible ou incomplet ; repli IDW régional": "NASA POWER point unavailable or incomplete; falling back to regional IDW",
    "Données régionales du pôle": "Regional hub data",
    "Rendement saisi par l'agronome": "Yield entered by the agronomist",
    "World Bank — rendement céréalier national agrégé (proxy, non spécifique à la culture)": "World Bank — aggregated national cereal yield (proxy, not crop-specific)",
    "Hypothèse FreeData : 834.6 kg/ha (proxy céréalier national, non spécifique à la culture; à confirmer)": "FreeData assumption: 834.6 kg/ha (national cereal proxy, not crop-specific; to be confirmed)",
    "Estimation pédologique SoilGrids (zone)": "SoilGrids soil estimate (zone)",
    "Estimé Satellite (Labo requis pour débloquer les 15 pts restants).": "Satellite estimate (lab required to unlock the remaining 15 pts).",
    "Estimé Satellite (Labo requis pour débloquer les 15 pts restants)": "Satellite estimate (lab required to unlock the remaining 15 pts)",
    "Estimation pédologique satellitaire": "Satellite soil estimate",
    "pH du sol (labo)": "Soil pH (lab)",
    "Texture du sol (labo)": "Soil texture (lab)",
    "Matière organique (%)": "Organic matter (%)",
    "Modérée": "Moderate",
    "Défavorable": "Unfavorable",
    "Absence d'analyse physique de sol : réaliser 3 prélèvements composites (0–20 cm) avant engagement financier.": "No physical soil analysis: take 3 composite samples (0–20 cm) before any financial commitment.",
    "Humidité zone racinaire (Juin–Sept)": "Root-zone moisture (Jun–Sep)",
    "Déficit": "Deficit",
    "NASA POWER Agro (IDW régional)": "NASA POWER Agro (regional IDW)",
    "Humidité de surface (0–5 cm)": "Surface moisture (0–5 cm)",
    "Réaction du sol (pH eau)": "Soil reaction (water pH)",
    "Non mesuré (0–20 cm)": "Not measured (0–20 cm)",
    "Estimé — plutôt bon": "Estimated — fairly good",
    "Estimé — à surveiller": "Estimated — to monitor",
    "Texture & Matière Organique": "Texture & Organic Matter",
    "Éléments nutritifs (N-P-K)": "Nutrients (N-P-K)",
    "À analyser en laboratoire": "To be analyzed in a laboratory",
    "Selon texture et culture": "Depending on texture and crop",
    "Estimation régionale": "Regional estimate",
    "SoilGrids 2.0 — pôle régional, pas mesure parcellaire": "SoilGrids 2.0 — regional hub, not a plot measurement",
    "privilégier des variétés améliorées à cycle intermédiaire (95–110 jours) avec semis groupé dès installation des pluies.": "favor improved intermediate-cycle varieties (95–110 days) with grouped sowing as soon as the rains set in.",
    "privilégier des variétés hâtives (cycle court 85–90 jours) avec paillage de conservation pour sécuriser la fin de cycle.": "favor early varieties (short cycle 85–90 days) with conservation mulching to secure the end of the cycle.",
    "Protocole d'échantillonnage sol (labo non fourni) : réaliser 3 prélèvements composites à 0–20 cm de profondeur et demander en laboratoire : pH eau, granulométrie, carbone organique, N total, P assimilable et K échangeable.": "Soil sampling protocol (lab not provided): take 3 composite samples at 0–20 cm depth and request from the laboratory: water pH, particle size, organic carbon, total N, available P and exchangeable K.",
    "Alerte climatique sahélienne : Maïs pluvial déconseillé sans irrigation d'appoint dans cette zone sahélienne ; sécuriser le bilan hydrique par zaï ou diguettes anti-érosives.": "Sahelian climate alert: rainfed maize not recommended without supplemental irrigation in this Sahelian zone; secure the water balance with zaï pits or anti-erosion bunds.",
    "Mesures de sol déclarées par l'utilisateur — non vérifiées": "Soil measurements declared by the user — unverified",
    "SoilGrids 2.0 — estimation régionale non parcellaire": "SoilGrids 2.0 — regional estimate, not plot-level",
    "Estimation pédologique régionale indisponible": "Regional soil estimate unavailable",
    "#1 Recommandé": "#1 Recommended",
    "Pré-diagnostic Zonal & Économique (Mesures sol non fournies)": "Zonal & Economic Pre-diagnosis (Soil measurements not provided)",
    "Diagnostic d'Audit Parcellaire & Marché (Pré-Achat)": "Plot & Market Audit Diagnosis (Pre-Purchase)",
    "estimation non caractérisée": "uncharacterized estimate",
    "Pôle régional manquant.": "Regional hub missing.",
    "Aucune culture cible évaluée.": "No target crop evaluated.",
    "Provenance (source/licence) incomplète.": "Provenance (source/license) incomplete.",
    "MESURES DÉCLARÉES — NON VÉRIFIÉES": "DECLARED MEASUREMENTS — UNVERIFIED",
    "Maîtrisé": "Controlled",
    "Radar National Agro-Marché (Alerte Précoce & Allocation Campagne)": "National Agro-Market Radar (Early Warning & Campaign Allocation)",
    "La superficie déclarée sert uniquement à mettre à l'échelle la production et le revenu brut estimés. Elle ne transforme pas les mesures au point GPS ou les estimations régionales en moyennes de parcelle. Une géométrie de parcelle est nécessaire pour une extraction zonale.": "The declared area is only used to scale estimated production and gross revenue. It does not turn GPS-point measurements or regional estimates into plot averages. A plot geometry is required for zonal extraction.",
    "Moyenne pondérée 0-30 cm au point central de la zone (ou médiane des points voisins si le centre est masqué).": "Weighted mean 0-30 cm at the central point of the zone (or median of neighboring points if the center is masked).",
    "NASA : aucune restriction d'usage, citation requise": "NASA: no usage restriction, citation required",
    "NASA POWER (climatologie mensuelle)": "NASA POWER (monthly climatology)",
    "Moyenne mensuelle au point central de la zone ; la période de la moyenne n'est pas précisée dans le fichier source.": "Monthly mean at the central point of the zone; the averaging period is not specified in the source file.",
    "Mil": "Millet",
    "Sorgho rouge": "Red sorghum",
    "Maïs blanc": "White maize",
    "Arachide": "Groundnut",
    "Riz local": "Local rice",
    "Sésame": "Sesame",
    "Bon": "Good",
    "Modéré": "Moderate",
    "Attention": "Caution",
    "Mesuré": "Measured",
    "Estimé": "Estimated",
    "À analyser": "To analyze",
}


def _tpl(fr: str, en: str) -> tuple[re.Pattern[str], str]:
    """Construit (motif, gabarit) à partir de deux textes avec des {champs}."""
    parts = re.split(r"(\{[a-z0-9_]+\})", fr)
    regex = ""
    for part in parts:
        m = re.fullmatch(r"\{([a-z0-9_]+)\}", part)
        regex += f"(?P<{m.group(1)}>.+?)" if m else re.escape(part)
    return re.compile(f"^{regex}$", re.S), en


AGRO_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    _tpl("Aucune donnée de prix vérifiée pour {a} à {b}.", "No verified price data for {a} at {b}."),
    _tpl("Arbitrage Expédition ({a})", "Shipping arbitrage ({a})"),
    _tpl("pH du sol ({a})", "Soil pH ({a})"),
    _tpl("Texture du sol ({a})", "Soil texture ({a})"),
    _tpl("Texture « {a} » peu adaptée", "Texture “{a}” poorly suited"),
    _tpl("Matière organique % ({a})", "Organic matter % ({a})"),
    _tpl("Matière organique faible ({a} %)", "Low organic matter ({a} %)"),
    _tpl("Humidité racinaire saisonnière favorable ({a} en juin–sept., NASA POWER).", "Favorable seasonal root-zone moisture ({a} in Jun–Sep, NASA POWER)."),
    _tpl("Humidité racinaire correcte en saison des pluies ({a}).", "Adequate root-zone moisture in the rainy season ({a})."),
    _tpl("Humidité racinaire modérée ({a}) : privilégier les variétés rustiques.", "Moderate root-zone moisture ({a}): favor hardy varieties."),
    _tpl("Déficit hydrique structurel en saison des pluies ({a} < 0.30).", "Structural water deficit in the rainy season ({a} < 0.30)."),
    _tpl("{a} année(s) critique(s) (< 0.45 en juil.–août) observée(s) sur {b}.", "{a} critical year(s) (< 0.45 in Jul–Aug) observed over {b}."),
    _tpl("Estimé SoilGrids de la zone (plafonné à {a}/30 : mesures labo requises pour le reste)", "SoilGrids estimate for the zone (capped at {a}/30: lab measurements required for the rest)"),
    _tpl("Estimé SoilGrids de la zone, plafonné à {a}/30 (labo requis pour le reste)", "SoilGrids estimate for the zone, capped at {a}/30 (lab required for the rest)"),
    _tpl("Sol estimé par SoilGrids (pH zonal {a}) : score pédologique plafonné à {b}/30 sans mesures labo.", "Soil estimated by SoilGrids (zonal pH {a}): soil score capped at {b}/30 without lab measurements."),
    _tpl("Sol estimé SoilGrids (zonal, plafonné à {a}/30) : mesures labo requises pour un diagnostic de terrain.", "SoilGrids soil estimate (zonal, capped at {a}/30): lab measurements required for a field diagnosis."),
    _tpl("pH mesuré optimal ({a}) pour les cultures cibles.", "Measured pH optimal ({a}) for the target crops."),
    _tpl("pH mesuré hors zone optimale ({a}).", "Measured pH outside the optimal range ({a})."),
    _tpl("Texture « {a} » adaptée à la culture ({b}).", "Texture “{a}” suited to the crop ({b})."),
    _tpl("Texture « {a} » sub-optimale pour {b}.", "Texture “{a}” sub-optimal for {b}."),
    _tpl("Excellente accessibilité logistique ({a} km du pôle {b}).", "Excellent logistics accessibility ({a} km from hub {b})."),
    _tpl("Bonne accessibilité logistique ({a} km du pôle {b}).", "Good logistics accessibility ({a} km from hub {b})."),
    _tpl("Parcelle enclavée ({a} km du pôle) : décote bord-champ de 22 % appliquée.", "Remote plot ({a} km from the hub): 22 % farm-gate discount applied."),
    _tpl("CA basé sur le proxy céréalier national ({a} kg/ha World Bank) : saisir un rendement terrain pour affiner cette culture non céréalière.", "Revenue based on the national cereal proxy ({a} kg/ha World Bank): enter a field yield to refine this non-cereal crop."),
    _tpl("World Bank — rendement céréalier national (proxy non spécifique à la culture; {a})", "World Bank — national cereal yield (proxy not crop-specific; {a})"),
    _tpl("Humidité racinaire basse ({a} < {b})", "Low root-zone moisture ({a} < {b})"),
    _tpl("Humidité racinaire saisonnière favorable ({a} en juin–sept., NASA POWER IDW).", "Favorable seasonal root-zone moisture ({a} in Jun–Sep, NASA POWER IDW)."),
    _tpl("Humidité racinaire modérée/faible ({a}) : privilégier des cycles courts (85–90 j).", "Moderate/low root-zone moisture ({a}): favor short cycles (85–90 d)."),
    _tpl("pH eau mesuré optimal ({a}, norme 5.8–7.0).", "Measured water pH optimal ({a}, standard 5.8–7.0)."),
    _tpl("pH acide ({a} < 5.5) : prévoir un amendement calcique (chaulage) avant labour.", "Acidic pH ({a} < 5.5): plan a calcium amendment (liming) before plowing."),
    _tpl("Texture mesurée sur terrain : {a}.", "Texture measured in the field: {a}."),
    _tpl("pH mesuré ({a}) éloigné de l'estimation zonale SoilGrids ({b}) : vérifier le prélèvement ; la mesure de terrain prévaut.", "Measured pH ({a}) differs from the SoilGrids zonal estimate ({b}): check the sampling; the field measurement prevails."),
    _tpl("Sol de la zone estimé par SoilGrids (pH {a}, texture {b}) : indicatif, à confirmer par analyse.", "Zone soil estimated by SoilGrids (pH {a}, texture {b}): indicative, to be confirmed by analysis."),
    _tpl("Estimé (Ratio Surf/RZ = {a})", "Estimated (Surf/RZ ratio = {a})"),
    _tpl("Conseil variétal & calendrier ({a}) : {b} (humidité racinaire {c}).", "Varietal advice & calendar ({a}): {b} (root-zone moisture {c})."),
    _tpl("Correction pédologique (pH acide {a} < 5.5) : prévoir un amendement calcique (chaulage) avant labour et un apport organique.", "Soil correction (acidic pH {a} < 5.5): plan a calcium amendment (liming) before plowing and an organic input."),
    _tpl("Correction pédologique (pH alcalin {a} > 7.8) : incorporer du compost / matière organique (> 1.5 %) pour tamponner le sol.", "Soil correction (alkaline pH {a} > 7.8): incorporate compost / organic matter (> 1.5 %) to buffer the soil."),
    _tpl("Suivi pédologique : paramètres mesurés compatibles ; maintenir une fumure organo-minérale fractionnée (N-P-K) au sarclage.", "Soil monitoring: measured parameters compatible; maintain split organo-mineral fertilization (N-P-K) at weeding."),
    _tpl("Commercialisation & logistique ({a}) : prix bord-champ estimé à {b} FCFA/kg ; le marché déficitaire le plus rémunérateur est {c} ({d} FCFA/kg), soit un gain brut potentiel de +{e} FCFA par sac de 100 kg (hors transport).", "Marketing & logistics ({a}): estimated farm-gate price {b} FCFA/kg; the most rewarding deficit market is {c} ({d} FCFA/kg), a potential gross gain of +{e} FCFA per 100 kg bag (excluding transport)."),
    _tpl("Commercialisation & logistique ({a}) : prix bord-champ estimé à {b} FCFA/kg après décote logistique de -{c}%{d}.", "Marketing & logistics ({a}): estimated farm-gate price {b} FCFA/kg after a logistics discount of -{c}%{d}."),
    _tpl(" ({a} km du pôle {b})", " ({a} km from hub {b})"),
    _tpl(" (pôle {a})", " (hub {a})"),
    _tpl("Risque hydrique interannuel : {a} année(s) critique(s) (< 0.45 en juil.–août) détectée(s) ; prévoir un semis échelonné et des diguettes anti-érosives.", "Interannual water risk: {a} critical year(s) (< 0.45 in Jul–Aug) detected; plan staggered sowing and anti-erosion bunds."),
    _tpl(" (plafond du modèle : {a}/30 pts)", " (model cap: {a}/30 pts)"),
    _tpl("Mesures sol laboratoire non fournies : la composante sol repose sur une {a}{b} et doit être confirmée par une analyse physique.", "Laboratory soil measurements not provided: the soil component relies on a {a}{b} and must be confirmed by a physical analysis."),
]


def translate_agro(text: str) -> str | None:
    """Renvoie la traduction anglaise d'un texte agro, ou None si inconnu."""
    hit = AGRO_EXACT.get(text)
    if hit:
        return hit
    for pattern, template in AGRO_PATTERNS:
        m = pattern.match(text)
        if m:
            groups = {k: (translate_agro(v) or v.replace(" vs normale", " vs normal")) for k, v in m.groupdict().items()}
            return template.format(**groups)
    return None
