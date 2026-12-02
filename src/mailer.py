"""Envoi d'e-mails transactionnels (réinitialisation de mot de passe).

Fournisseur : Resend (API HTTPS). Variables d'environnement :
  RESEND_API_KEY  clé d'API (obligatoire pour envoyer)
  MAIL_FROM       expéditeur vérifié, ex. « FreeData.AI <no-reply@votre-domaine.td> »
  APP_PUBLIC_URL  URL publique du frontend, ex. https://freedata-ai.onrender.com
Sans RESEND_API_KEY / MAIL_FROM, `mail_configured()` renvoie False et rien n'est envoyé.
"""

from __future__ import annotations

import html
import json
import logging
import os
import urllib.request
from urllib.parse import quote

logger = logging.getLogger(__name__)

_RESEND_URL = "https://api.resend.com/emails"


def mail_configured() -> bool:
    return bool(os.getenv("RESEND_API_KEY", "").strip() and os.getenv("MAIL_FROM", "").strip())


def build_reset_link(token: str) -> str:
    base = os.getenv("APP_PUBLIC_URL", "").strip().rstrip("/")
    return f"{base}/?reset_token={quote(token, safe='')}"


def send_password_reset_email(to_email: str, token: str, *, ttl_minutes: int, lang: str = "fr") -> bool:
    """Envoie le lien de réinitialisation. Retourne True si le fournisseur a accepté l'envoi."""
    if not mail_configured():
        return False
    link = build_reset_link(token)
    safe_link = html.escape(link, quote=True)
    if lang == "en":
        body = {
            "from": os.getenv("MAIL_FROM", "").strip(),
            "to": [to_email],
            "subject": "Reset your FreeData.AI password",
            "text": (
                "You asked to reset your FreeData.AI password.\n\n"
                f"Open this link (valid for {ttl_minutes} minutes, single use):\n{link}\n\n"
                "If you did not make this request, ignore this message: your password stays unchanged."
            ),
            "html": (
                "<p>You asked to reset your FreeData.AI password.</p>"
                f'<p><a href="{safe_link}">Choose a new password</a></p>'
                f"<p>This link is valid for {ttl_minutes} minutes and can be used once.</p>"
                "<p>If you did not make this request, ignore this message: "
                "your password stays unchanged.</p>"
            ),
        }
    else:
        body = _french_reset_body(to_email, safe_link, link, ttl_minutes)
    return _post_resend(body)


def _french_reset_body(to_email: str, safe_link: str, link: str, ttl_minutes: int) -> dict:
    return {
        "from": os.getenv("MAIL_FROM", "").strip(),
        "to": [to_email],
        "subject": "Réinitialisation de votre mot de passe FreeData.AI",
        "text": (
            "Vous avez demandé à réinitialiser votre mot de passe FreeData.AI.\n\n"
            f"Ouvrez ce lien (valable {ttl_minutes} minutes, utilisable une seule fois) :\n{link}\n\n"
            "Si vous n'êtes pas à l'origine de cette demande, ignorez ce message : votre mot de passe reste inchangé."
        ),
        "html": (
            "<p>Vous avez demandé à réinitialiser votre mot de passe FreeData.AI.</p>"
            f'<p><a href="{safe_link}">Choisir un nouveau mot de passe</a></p>'
            f"<p>Ce lien est valable {ttl_minutes} minutes et utilisable une seule fois.</p>"
            "<p>Si vous n'êtes pas à l'origine de cette demande, ignorez ce message : "
            "votre mot de passe reste inchangé.</p>"
        ),
    }


def _post_resend(body: dict) -> bool:
    req = urllib.request.Request(
        _RESEND_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {os.getenv('RESEND_API_KEY', '').strip()}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:  # noqa: S310 - URL fixe https
            return 200 <= resp.status < 300
    except Exception as exc:  # jamais de détail du fournisseur côté utilisateur
        logger.warning("Envoi e-mail de réinitialisation impossible : %s", type(exc).__name__)
        return False
