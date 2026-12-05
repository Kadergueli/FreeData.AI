"""Traductions EN des textes générés par le moteur Marché PRO (plan de campagne, compte d'exploitation).

Même principe que `i18n_agro` : chaînes entières exactes + gabarits `{x}`.
Un texte sans traduction reste en français ; les textes multi-lignes
(résumé WhatsApp) sont traduits ligne par ligne.
"""
from __future__ import annotations

import re

MARKET_EXACT: dict[str, str] = {
    # Mois
    "Janv.": "Jan.", "Fév.": "Feb.", "Mars": "Mar.", "Avr.": "Apr.", "Mai": "May", "Juin": "Jun.",
    "Juil.": "Jul.", "Août": "Aug.", "Sept.": "Sep.", "Oct.": "Oct.", "Nov.": "Nov.", "Déc.": "Dec.",
    # Profils
    "Petit commerçant / Débutant": "Small trader / Beginner",
    "Stockeur / Collecteur saisonnier": "Seasonal stockholder / Collector",
    "Grossiste / Coopérative": "Wholesaler / Cooperative",
    "Investisseur / Co-financeur": "Investor / Co-financier",
    # Scénarios
    "Scénario Prudent (Plancher 2024–2026)": "Prudent scenario (2024–2026 floor)",
    "Scénario Pic Soudure historique": "Historical lean-season peak scenario",
    "Scénario Central (Prévision ML t+1)": "Central scenario (ML forecast t+1)",
    "Scénario prudent (prix bas historique ou ML)": "Prudent scenario (historical low price or ML)",
    "Médiane Historique (Stockage)": "Historical median (storage)",
    "Plancher de stress (prix min observé 2024–2026)": "Stress floor (minimum observed price 2024–2026)",
    "Scénario central (prévision ML t+1)": "Central scenario (ML forecast t+1)",
    "Arbitrage stockage 90 jours (médiane historique)": "90-day storage arbitrage (historical median)",
    # Signaux marché
    "Fenêtre d'achat favorable (prix historiquement bas)": "Favorable buying window (historically low price)",
    "Prix historiquement élevé (prudence sur le stockage)": "Historically high price (caution on storage)",
    "Zone de prix intermédiaire (marge dépendante des frais)": "Intermediate price zone (margin depends on costs)",
    # Conseils stratégiques
    "Rotation courte (1–2 mois) : évitez d'immobiliser tout votre capital dans du stockage long ; privilégiez l'achat-revente rapide.": "Short rotation (1–2 months): avoid tying up all your capital in long storage; favor quick buy-and-resell.",
    "Conservez au moins 15 % de trésorerie de sécurité pour les imprévus de transport ou de manutention.": "Keep at least 15 % safety cash for unforeseen transport or handling costs.",
    "Surveillez le prix au coro et au sac de 100 kg pour protéger votre marge nette au détail.": "Monitor the price per coro and per 100 kg bag to protect your net retail margin.",
    "Stratégie temporelle : achetez uniquement lorsque le prix est dans le bas de son cycle historique (post-récolte) et visez la fenêtre de soudure.": "Timing strategy: buy only when the price is at the bottom of its historical cycle (post-harvest) and target the lean-season window.",
    "Anticipez le coût cumulé du magasinage et des pertes de conservation (charançons/humidité) sur toute la durée d'immobilisation.": "Anticipate the cumulative cost of warehousing and storage losses (weevils/humidity) over the whole holding period.",
    "Fractionnez vos ventes par paliers (ex. 50 % au début de la hausse, 50 % au pic saisonnier) pour sécuriser le capital.": "Split your sales into tranches (e.g. 50 % at the start of the rise, 50 % at the seasonal peak) to secure capital.",
    "Optimisez par volume (tonnes / camions) entre zones excédentaires et pôles déficitaires.": "Optimize by volume (tonnes / trucks) between surplus areas and deficit hubs.",
    "Vérifiez que l'écart brut entre provinces dépasse le coût réel du fret et des taxes routières avant affrètement.": "Check that the gross spread between provinces exceeds the real cost of freight and road taxes before chartering.",
    "Diversifiez sur 2 cultures complémentaires (ex. une céréale + une légumineuse/oléagineux) pour lisser le risque.": "Diversify across 2 complementary crops (e.g. a cereal + a legume/oilseed) to smooth risk.",
    "Évaluez la rentabilité sur le scénario Prudent (Plancher) avant de vous fier au pic saisonnier.": "Assess profitability on the Prudent (Floor) scenario before relying on the seasonal peak.",
    "Formalisez la traçabilité du stock (magasin, qualité des sacs, calendrier de sortie) et exigez un seuil de point mort clair.": "Formalize stock traceability (warehouse, bag quality, release calendar) and require a clear break-even threshold.",
    "Comparez le ROI annualisé sur 6 mois aux autres placements disponibles avant d'engager le capital.": "Compare the 6-month annualized ROI with other available investments before committing capital.",
    # Statuts et recommandations
    "Au moins une stratégie présente une marge centrale positive selon les hypothèses saisies.": "At least one strategy shows a positive central margin under the assumptions entered.",
    "Aucune opportunité ne satisfait actuellement les critères minimaux : capital permettant d'acheter au moins un sac et marge centrale positive après coûts déclarés. Modifiez les hypothèses ou attendez de nouvelles données.": "No opportunity currently meets the minimum criteria: capital sufficient to buy at least one bag and a positive central margin after declared costs. Change the assumptions or wait for new data.",
    "Données prévisionnelles insuffisantes pour comparer les provinces.": "Insufficient forecast data to compare provinces.",
    "Le jeu de données ne contient pas les champs de prévision et de période requis.": "The dataset does not contain the required forecast and period fields.",
    "Aucun prix prévisionnel valide avec un mois de référence explicite.": "No valid forecast price with an explicit reference month.",
    "Aucun mois de prévision commun à au moins deux provinces.": "No forecast month common to at least two provinces.",
    "Au moins deux provinces doivent avoir une prévision valide pour le même mois.": "At least two provinces must have a valid forecast for the same month.",
    "Les résultats sont des comparaisons de prix prévisionnels, pas une garantie de profit ni une validation logistique.": "Results are forecast price comparisons, not a profit guarantee or a logistics validation.",
    "Aucun écart positif entre les provinces couvertes pour cette période.": "No positive spread between the covered provinces for this period.",
    "Renseigner un coût de transport réellement obtenu avant d'interpréter une marge nette ou un ROI.": "Enter an actually obtained transport cost before interpreting a net margin or ROI.",
    "Renseigner le tonnage réellement prévu pour estimer un résultat total.": "Enter the tonnage actually planned to estimate a total result.",
    "Marge centrale et borne prudente après transport déclaré positives. Confirmer le fret, les pertes, le stockage, les taxes et la disponibilité du marché.": "Central margin and prudent bound after declared transport are positive. Confirm freight, losses, storage, taxes and market availability.",
    "Écart brut hors coût de transport et pertes logistiques.": "Gross spread excluding transport cost and logistics losses.",
    "stockage": "storage", "pertes": "losses", "manutention": "handling", "taxes": "taxes",
    "financement": "financing", "retours à vide": "empty return trips",
    # Compte d'exploitation
    "Rendement cible saisi par l'opérateur / agronome": "Target yield entered by the operator / agronomist",
    "Valeur technique de repli (834,6 kg/ha), non observée et non vérifiée": "Technical fallback value (834.6 kg/ha), not observed and unverified",
    "Semences": "Seeds", "Engrais & intrants": "Fertilizer & inputs", "Main-d'œuvre": "Labor",
    "Préparation sol & irrigation": "Land preparation & irrigation", "Récolte & sacs": "Harvest & bags",
    "Autres frais": "Other costs",
    "Mois 1 à 5 (Cycle cultural)": "Months 1 to 5 (Crop cycle)",
    "Différé saisonnier (semis, entretien, récolte)": "Seasonal deferral (sowing, upkeep, harvest)",
    "Mois 6 (Post-récolte immédiate)": "Month 6 (Immediate post-harvest)",
    "Remboursement principal après battage/vente initiale": "Main repayment after threshing / initial sale",
    "Mois 8 (Fenêtre stockage +60 j)": "Month 8 (Storage window +60 d)",
    "Solde sur arbitrage prix post-récolte": "Balance from post-harvest price arbitrage",
    "périmètre non précisé": "scope not specified",
    "Le périmètre géographique des prix historiques n'est pas identifié ; ne pas les interpréter comme des prix locaux.": "The geographic scope of historical prices is not identified; do not interpret them as local prices.",
    "Le périmètre géographique de la prévision ML n'est pas identifié.": "The geographic scope of the ML forecast is not identified.",
    "Aucune charge OPEX n'a été renseignée : l'EBITDA et le résultat net ne représentent pas une rentabilité opérationnelle fiable. Renseignez les coûts réels avant toute décision.": "No OPEX has been entered: EBITDA and net result do not represent reliable operating profitability. Enter the actual costs before any decision.",
    "DSCR non calculé : la durée, la fréquence et l'échéancier de remboursement du prêt ne sont pas renseignés. Le montant et le taux seuls ne suffisent pas.": "DSCR not calculated: the loan term, frequency and repayment schedule are not provided. Amount and rate alone are not enough.",
    "PAM-WFP (prévision FreeData.AI, sans NASA POWER)": "WFP (FreeData.AI forecast, without NASA POWER)",
    "Ratio CA brut estimé / capital prêté (indicatif, hors OPEX et intérêts)": "Estimated gross revenue / loan principal ratio (indicative, excluding OPEX and interest)",
    # Validateur qualité des études de marché (source sans accents)
    "Capital engagé conforme au StudyContext.": "Committed capital consistent with the StudyContext.",
    "Politique de réinvestissement conforme au StudyContext.": "Reinvestment policy consistent with the StudyContext.",
    "La politique de réinvestissement ne correspond pas à la consigne client.": "The reinvestment policy does not match the client instruction.",
    "Aligner reinvest_enabled sur StudyContext.budget_and_assumptions['reinvest'].": "Align reinvest_enabled with StudyContext.budget_and_assumptions['reinvest'].",
    "Consigne CAPEX = 0 (88/0/12) respectée.": "CAPEX = 0 instruction (88/0/12) respected.",
    "Consigne sans équipement (CAPEX = 0) non appliquée.": "No-equipment instruction (CAPEX = 0) not applied.",
    "Activer zero_capex=True dans allocate_capital().": "Enable zero_capex=True in allocate_capital().",
    "Contradictions détectées dans les consignes utilisateur (clarification recommandée).": "Contradictions detected in the user instructions (clarification recommended).",
    "Province d'origine manquante.": "Origin province missing.",
    "Fournir une province d'origine valide.": "Provide a valid origin province.",
    "Laisser dest_province à None pour un marché local ou choisir une destination distincte.": "Leave dest_province as None for a local market or choose a distinct destination.",
    "Cohérence géographique du corridor vérifiée.": "Corridor geographic consistency verified.",
    "Dédupliquer les séries (province, market_name, commodity_std, forecast_month).": "Deduplicate the series (province, market_name, commodity_std, forecast_month).",
    "Aucun doublon détecté dans les séries de marché.": "No duplicates detected in the market series.",
    "Exclure ou corriger les séries sans prix positif fini.": "Exclude or fix series without a finite positive price.",
    "Prix observés et prévisions t+1 valides.": "Observed prices and t+1 forecasts valid.",
    "Vérifier l'alignement chronologique entre observations et prévisions t+1.": "Check the chronological alignment between observations and t+1 forecasts.",
    "Chronologie historique / prévision cohérente.": "Historical / forecast timeline consistent.",
    "Valeurs de capital négatives ou nulles détectées.": "Negative or zero capital values detected.",
    "Vérifier que capital > 0 et postes >= 0.": "Check that capital > 0 and line items >= 0.",
    "Recalculer l'allocation via allocate_capital().": "Recompute the allocation via allocate_capital().",
    "Équilibre de l'allocation du capital vérifié (BFR + CAPEX + Réserve = Total).": "Capital allocation balance verified (WC + CAPEX + Reserve = Total).",
    "Coût unitaire rendu incohérent avec Achat + Transport + Sacherie.": "Landed unit cost inconsistent with Purchase + Transport + Bagging.",
    "Recalculer unit_landed_cost.": "Recompute unit_landed_cost.",
    "Coût unitaire rendu vérifié.": "Landed unit cost verified.",
    "Incohérence entre chiffre d'affaires, marge brute et résultat net Cycle 1.": "Inconsistency between revenue, gross margin and net result for Cycle 1.",
    "Vérifier les formules de marge et résultat net dans build_professional_business_plan().": "Check the margin and net result formulas in build_professional_business_plan().",
    "Formules CA, marge brute et résultat net Cycle 1 vérifiées.": "Revenue, gross margin and net result formulas for Cycle 1 verified.",
    "Point mort incohérent avec les coûts et le volume vendable.": "Break-even inconsistent with costs and sellable volume.",
    "Recalculer break_even_price_per_kg.": "Recompute break_even_price_per_kg.",
    "Calcul du point mort vérifié.": "Break-even calculation verified.",
    "En mode BFR constant, la trésorerie cumulée doit égaler Réserve + Somme des résultats nets.": "In constant working-capital mode, cumulative cash must equal Reserve + Sum of net results.",
    "Corriger la boucle de projection 6 mois pour reinvest=False.": "Fix the 6-month projection loop for reinvest=False.",
    "Cohérence BFR constant et flux de trésorerie M1-M6 vérifiée.": "Constant working capital and M1-M6 cash flow consistency verified.",
    "Distinction bénéfice comptable vs trésorerie cumulée M1-M6 vérifiée.": "Distinction between accounting profit and cumulative M1-M6 cash verified.",
    "Aucun test de sensibilité fourni.": "No sensitivity test provided.",
    "Source primaire des prix non renseignée dans les métadonnées du jeu de données.": "Primary price source not stated in the dataset metadata.",
    "Marquer is_available=False et signaler la lacune de données.": "Set is_available=False and flag the data gap.",
    "Porte QA échouée : mesures de sol requises pour un Diagnostic de terrain.": "QA gate failed: soil measurements required for a Field diagnosis.",
    # Validations
    "Tous les paramètres financiers doivent être des nombres finis.": "All financial parameters must be finite numbers.",
    "La superficie doit être comprise entre 0 et 500 000 hectares.": "The area must be between 0 and 500,000 hectares.",
    "La décote bord-champ doit être comprise entre 0 et 50 %.": "The farm-gate discount must be between 0 and 50 %.",
    "Les coûts et financements doivent être positifs ou nuls.": "Costs and financing must be zero or positive.",
    "Le taux d’intérêt doit être compris entre 0 et 100 %.": "The interest rate must be between 0 and 100 %.",
    "Le rendement cible doit être compris entre 0 et 50 000 kg/ha.": "The target yield must be between 0 and 50,000 kg/ha.",
    "Le seuil de prix (XAF/kg) doit être strictement positif.": "The price threshold (XAF/kg) must be strictly positive.",
}


def _tpl(fr: str, en: str) -> tuple[re.Pattern[str], str]:
    parts = re.split(r"(\{[a-z]\})", fr)
    rx = "".join(f"(?P<{p[1]}>[^\n]+?)" if re.fullmatch(r"\{[a-z]\}", p) else re.escape(p) for p in parts)
    return re.compile(rf"^{rx}$"), en


MARKET_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    _tpl("Culture non supportée en Marché PRO V1 : {a}. Cultures autorisées : {b}.", "Crop not supported in Market PRO V1: {a}. Allowed crops: {b}."),
    _tpl("Écart brut de {a} FCFA/kg. Saisir un coût réel de transport avant toute estimation de marge.", "Gross spread of {a} FCFA/kg. Enter an actual transport cost before any margin estimate."),
    _tpl("Marge après transport déclaré : {a} FCFA/kg, avant stockage, pertes, manutention et taxes.", "Margin after declared transport: {a} FCFA/kg, before storage, losses, handling and taxes."),
    _tpl("Marge centrale après transport déclaré : {a} FCFA/kg. Intervalle de prévision incomplet : résultat central uniquement.", "Central margin after declared transport: {a} FCFA/kg. Incomplete forecast interval: central result only."),
    _tpl("Marge centrale après transport : {a} FCFA/kg, mais l'intervalle de prévision ne confirme pas une marge positive.", "Central margin after transport: {a} FCFA/kg, but the forecast interval does not confirm a positive margin."),
    _tpl("MAPE historique global de la culture : {a} %. Cette mesure n'est pas une marge d'erreur garantie pour chaque province ou corridor.", "Overall historical MAPE of the crop: {a} %. This measure is not a guaranteed error margin for each province or corridor."),
    _tpl("Scénario Central (Horizon {a} mois)", "Central scenario ({a}-month horizon)"),
    _tpl("Proxy céréalier national World Bank 2020–2024 ({a} kg/ha), non spécifique à la parcelle", "World Bank national cereal proxy 2020–2024 ({a} kg/ha), not plot-specific"),
    _tpl("Prix historiques de {a} indisponibles dans {b} : repli sur {c}. Ne pas interpréter ces prix comme des prix locaux.", "Historical prices for {a} unavailable in {b}: falling back to {c}. Do not interpret these prices as local prices."),
    _tpl("Aucun prix historique exploitable pour {a} dans le périmètre analysé.", "No usable historical price for {a} in the analyzed scope."),
    _tpl("Prévision ML de {a} indisponible dans {b} : repli sur {c}. Ne pas interpréter cette prévision comme locale.", "ML forecast for {a} unavailable in {b}: falling back to {c}. Do not interpret this forecast as local."),
    _tpl("Aucune prévision ML exploitable pour {a} dans le périmètre analysé.", "No usable ML forecast for {a} in the analyzed scope."),
    _tpl("Aucun rendement saisi ni proxy national disponible : valeur technique de repli ({a} kg/ha), non observée. Saisissez un rendement parcellaire cible avant toute décision.", "No yield entered and no national proxy available: technical fallback value ({a} kg/ha), not observed. Enter a target plot yield before any decision."),
    _tpl("Rendement basé sur le proxy céréalier national World Bank ({a} kg/ha), non spécifique à la parcelle : saisir un rendement parcellaire cible pour un dossier investisseur.", "Yield based on the World Bank national cereal proxy ({a} kg/ha), not plot-specific: enter a target plot yield for an investor file."),
    _tpl("Incertitude prix ML hors-temps : ±{a}% MAPE historique sur {b}.", "Out-of-time ML price uncertainty: ±{a}% historical MAPE on {b}."),
    _tpl("Section demandée '{a}' présente.", "Requested section '{a}' present."),
    _tpl("Section demandée '{a}' absente du rapport final.", "Requested section '{a}' missing from the final report."),
    _tpl("Inclure la section '{a}' dans SectionGenerator / select_sections.", "Include section '{a}' in SectionGenerator / select_sections."),
    _tpl("Section exclue '{a}' présente à tort dans le rapport.", "Excluded section '{a}' wrongly present in the report."),
    _tpl("Retirer la section '{a}' du rapport généré.", "Remove section '{a}' from the generated report."),
    _tpl("Section exclue '{a}' correctement omise.", "Excluded section '{a}' correctly omitted."),
    _tpl("Capital du rapport ({a}) différent du StudyContext ({b}).", "Report capital ({a}) differs from the StudyContext ({b})."),
    _tpl("Origine et destination identiques ({a}).", "Identical origin and destination ({a})."),
    _tpl("{a} enregistrement(s) de marché en doublon détecté(s).", "{a} duplicate market record(s) detected."),
    _tpl("{a} série(s) avec prix observé ou prévision invalide.", "{a} series with invalid observed price or forecast."),
    _tpl("{a} série(s) avec forecast_month <= last_observed_month.", "{a} series with forecast_month <= last_observed_month."),
    _tpl("{a} variation(s) extrême(s) (>3x ou <0.25x) détectée(s) dans les prévisions.", "{a} extreme variation(s) (>3x or <0.25x) detected in the forecasts."),
    _tpl("Taille d'échantillon limitée ({a} observation(s)).", "Limited sample size ({a} observation(s))."),
    _tpl("Somme BFR+CAPEX+Réserve ({a}) != Capital total ({b}).", "Sum of WC+CAPEX+Reserve ({a}) != Total capital ({b})."),
    _tpl("Source primaire tracée : {a}.", "Primary source traced: {a}."),
    _tpl("Section '{a}' marquée disponible sans données mesurées.", "Section '{a}' marked available without measured data."),
    # Résumé WhatsApp (ligne à ligne)
    _tpl("Plan Campagne FreeData.td ({a})", "FreeData.td Campaign Plan ({a})"),
    _tpl("• Produit : {a} | Ville : {b}", "• Product: {a} | City: {b}"),
    _tpl("• Capital : {a} FCFA → {b} sacs ({c} kg) ≈ {d} coros", "• Capital: {a} FCFA → {b} bags ({c} kg) ≈ {d} coros"),
    _tpl("• Prix achat : {a} F/kg ({b} F/sac | {c} F/coro)", "• Purchase price: {a} F/kg ({b} F/bag | {c} F/coro)"),
    _tpl("• Signal marché : {a} (percentile {b}%)", "• Market signal: {a} (percentile {b}%)"),
    _tpl("• Point mort : {a} F/kg | Horizon : {b} mois ({c})", "• Break-even: {a} F/kg | Horizon: {b} months ({c})"),
    _tpl("• Point mort : {a} F/kg | Horizon : {b} mois ()", "• Break-even: {a} F/kg | Horizon: {b} months"),
    _tpl("• Gain estimé (Central) : {a} FCFA ({b}%)", "• Estimated gain (Central): {a} FCFA ({b}%)"),
]


def translate_market(text: str) -> str | None:
    """Traduction anglaise d'un texte Marché PRO, ou None si inconnu."""
    hit = MARKET_EXACT.get(text)
    if hit:
        return hit
    for pattern, template in MARKET_PATTERNS:
        m = pattern.match(text)
        if m:
            groups = {k: _tr_group(v) for k, v in m.groupdict().items()}
            return template.format(**groups)
    if "\n" in text:
        lines = text.split("\n")
        out = [translate_market(line) or line for line in lines]
        if out != lines:
            return "\n".join(out)
    return None


def _tr_group(value: str) -> str:
    if "," in value and value not in MARKET_EXACT:
        return ", ".join(_tr_group(p) for p in value.split(", "))
    hit = translate_market(value)
    if hit:
        return hit
    from .i18n import translate  # crops, provinces, libellés déjà connus

    return translate(value, "en")
