"""Traduction des messages serveur (français = langue source, anglais en option).

Le client envoie `Accept-Language` ; le middleware de `api/server.py` traduit le
champ `detail` des réponses d'erreur. Un message sans traduction reste en
français : jamais de clé brute exposée à l'utilisateur.
"""
from __future__ import annotations

import re
from typing import Optional

SUPPORTED = ("fr", "en")


def pick_language(accept_language: Optional[str]) -> str:
    """Retourne 'en' ou 'fr' d'après l'en-tête Accept-Language (français par défaut)."""
    if not isinstance(accept_language, str):
        return "fr"
    for part in accept_language.split(","):
        code = part.split(";")[0].strip().lower()[:2]
        if code in SUPPORTED:
            return code
    return "fr"


# Messages statiques : texte français exact -> anglais.
EN_EXACT: dict[str, str] = {
    "Paramètres du plan de campagne manquants.": "Campaign plan parameters are missing.",
    "Paramètres du compte d'exploitation manquants.": "Operating account parameters are missing.",
    "Aucune opportunité viable pour ces hypothèses.": "No viable opportunity for these assumptions.",
    "Accès administrateur révoqué pour ce jeton.": "Administrator access has been revoked for this token.",
    "Alerte introuvable.": "Alert not found.",
    "Assistant très sollicité. Réessayez dans un instant.": "The assistant is very busy. Please try again in a moment.",
    "Authentification Bearer requise.": "Bearer authentication required.",
    "Authentification requise (Bearer token).": "Authentication required (Bearer token).",
    "Authentification requise (Bearer token, X-Premium-Key, ou X-User-Id).": "Authentication required (Bearer token, X-Premium-Key or X-User-Id).",
    "Authentification requise pour associer un projet.": "You must be signed in to link a project.",
    "Ce lien de partage a été désactivé.": "This share link has been disabled.",
    "Clé API développeur invalide.": "Invalid developer API key.",
    "Clé premium invalide.": "Invalid premium key.",
    "Compte introuvable ou supprimé. Veuillez vous reconnecter.": "Account not found or deleted. Please sign in again.",
    "Compte introuvable.": "Account not found.",
    "Compte suspendu par l'administrateur. Contactez le support.": "Account suspended by the administrator. Please contact support.",
    "Confirmation explicite requise (?confirm=true).": "Explicit confirmation required (?confirm=true).",
    "Conversation introuvable.": "Conversation not found.",
    "Document introuvable.": "Document not found.",
    "Données agro-climatiques non encore disponibles pour cette zone.": "Agro-climatic data is not yet available for this area.",
    "Données non chargées. Réessayez dans quelques instants.": "Data not loaded. Please try again in a few moments.",
    "Données purgées, mais la suppression du compte doit être relancée.": "Data purged, but the account deletion must be retried.",
    "En-tête Content-Length requis.": "Content-Length header required.",
    "Encodage base64 CSV invalide.": "Invalid CSV base64 encoding.",
    "Encodage base64 invalide.": "Invalid base64 encoding.",
    "Fichier CSV trop volumineux (limite maximale : 5 Mo).": "CSV file too large (maximum: 5 MB).",
    "Fournissez 'csv_base64' ou 'csv_text'.": "Provide 'csv_base64' or 'csv_text'.",
    "Fournissez entre 2 et 4 diagnostics ou terrains candidats à comparer.": "Provide between 2 and 4 assessments or plots to compare.",
    "Historique insuffisant pour valider le modèle.": "Not enough history to validate the model.",
    "Jeton Bearer invalide ou expiré.": "Invalid or expired Bearer token.",
    "Jeton administrateur invalide.": "Invalid administrator token.",
    "Jeton administrateur requis pour les décisions de gouvernance.": "Administrator token required for governance decisions.",
    "Jeton administrateur requis.": "Administrator token required.",
    "Jeton de partage illisible.": "Unreadable share token.",
    "Jeton de partage invalide.": "Invalid share token.",
    "La réinitialisation par e-mail n'est pas disponible pour le moment. Contactez le support.": "Password reset by email is not available at the moment. Please contact support.",
    "La superficie réelle de la parcelle (en hectares) est obligatoire pour calculer la production et les projections économiques.": "The actual plot area (in hectares) is required to compute production and economic projections.",
    "Lien de partage expiré.": "Share link expired.",
    "Produit inconnu.": "Unknown product.",
    "Projet introuvable ou accès non autorisé.": "Project not found or access denied.",
    "Projet partagé introuvable.": "Shared project not found.",
    "Province inconnue.": "Unknown province.",
    "Rechargement impossible ; l'ancien état reste servi.": "Reload failed; the previous state is still being served.",
    "Requête trop volumineuse.": "Request too large.",
    "Saisissez les deux coordonnées GPS (latitude et longitude), ou laissez les deux champs vides.": "Enter both GPS coordinates (latitude and longitude), or leave both fields empty.",
    "Session expirée (mot de passe modifié). Veuillez vous reconnecter.": "Session expired (password changed). Please sign in again.",
    "Session invalide, révoquée ou expirée.": "Session invalid, revoked or expired.",
    "Session révoquée. Veuillez vous reconnecter.": "Session revoked. Please sign in again.",
    "Session trop ancienne : reconnectez-vous avec votre mot de passe.": "Session too old: please sign in again with your password.",
    "Signature de partage invalide.": "Invalid share signature.",
    "Tous les prix doivent être finis et strictement positifs.": "All prices must be finite and strictly positive.",
    "Vérification des autorisations temporairement indisponible. Réessayez.": "Permission check temporarily unavailable. Please try again.",
    "Vérification du compte temporairement indisponible. Réessayez.": "Account check temporarily unavailable. Please try again.",
    "Administration désactivée : ADMIN_TOKEN / ADMIN_TOKENS non configuré.": "Administration disabled: ADMIN_TOKEN / ADMIN_TOKENS is not configured.",
    "Aucune donnée climatique exploitable n'est disponible pour cette localisation : la source satellitaire ponctuelle et les données régionales sont indisponibles.": "No usable climate data is available for this location: both the point satellite source and regional data are unavailable.",
    "Aucune donnée régionale disponible pour cette zone. Fournissez les coordonnées GPS pour tenter une extraction satellitaire ponctuelle.": "No regional data is available for this area. Provide GPS coordinates to attempt a point satellite extraction.",
    "Partage désactivé : AUTH_SECRET non configuré.": "Sharing disabled: AUTH_SECRET is not configured.",
    "Provenance obligatoire : renseignez dataset_provenance.source (origine) et dataset_provenance.license (licence).": "Provenance required: fill in dataset_provenance.source (origin) and dataset_provenance.license (license).",
    "Webhook paiement non configuré (STRIPE_WEBHOOK_SECRET / PAYMENT_WEBHOOK_SECRET manquant).": "Payment webhook not configured (STRIPE_WEBHOOK_SECRET / PAYMENT_WEBHOOK_SECRET missing).",
    "Aucun passage pertinent n'a été retrouvé dans vos documents personnels pour cette demande.": "No relevant passage was found in your personal documents for this request.",
    "Connectez-vous pour consulter vos documents personnels.": "Sign in to access your personal documents.",
    "La recherche dans vos documents est temporairement indisponible. Réessayez dans un instant.": "Searching your documents is temporarily unavailable. Please try again in a moment.",
    "Adresse e-mail invalide.": "Invalid email address.",
    "Le mot de passe doit contenir entre 8 et 128 caractères.": "The password must be between 8 and 128 characters long.",
    "Le nouveau mot de passe doit contenir entre 8 et 128 caractères.": "The new password must be between 8 and 128 characters long.",
    "Ce lien de réinitialisation est invalide ou a expiré. Demandez-en un nouveau.": "This reset link is invalid or has expired. Please request a new one.",
    "Quota journalier de nouveaux documents indexés atteint.": "Daily limit for newly indexed documents reached.",
}

# Messages avec variables : motif français -> gabarit anglais.
EN_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"^Diagnostic introuvable : (?P<a>.+)$"), "Assessment not found: {a}"),
    (re.compile(r"^Données indisponibles pour (?P<a>.+)\.$"), "Data unavailable for {a}."),
    (re.compile(r"^Plafond de projets actifs atteint \((?P<a>\d+) max pour votre plan\)\. Archivez un projet ou passez à PRO\.$"),
     "Active project limit reached ({a} maximum for your plan). Archive a project or upgrade to PRO."),
    (re.compile(r"^(?P<a>.+) indisponible : offre partenaire non activée\.$"), "{a} unavailable: partner plan not activated."),
    (re.compile(r"^Zone inconnue\. Pôles couverts : (?P<a>.+)\.$"), "Unknown area. Covered hubs: {a}."),
    (re.compile(r"^Candidat #(?P<a>\d+) : pôle ou GPS valide requis\.$"), "Candidate #{a}: a valid hub or GPS position is required."),
]


def translate(message: str, lang: str) -> str:
    """Traduit un message serveur ; renvoie le texte d'origine si aucune traduction n'existe."""
    if lang != "en" or not isinstance(message, str):
        return message
    hit = EN_EXACT.get(message)
    if hit:
        return hit
    for pattern, template in EN_PATTERNS:
        m = pattern.match(message)
        if m:
            return template.format(**m.groupdict())
    from .i18n_agro import translate_agro

    hit = translate_agro(message)
    if hit:
        return hit
    from .i18n_market import translate_market

    return translate_market(message) or message


def translate_tree(value, lang: str):
    """Traduit récursivement les chaînes d'une structure JSON (textes générés par le moteur).

    Seules les chaînes entières connues sont remplacées : les données saisies par
    l'utilisateur (noms de projet, notes) restent inchangées.
    """
    if lang != "en":
        return value
    if isinstance(value, str):
        return translate(value, "en")
    if isinstance(value, list):
        return [translate_tree(v, "en") for v in value]
    if isinstance(value, dict):
        return {k: translate_tree(v, "en") for k, v in value.items()}
    return value
