"""Réinitialisation du mot de passe : jeton signé à usage unique, réponse sans énumération, e-mail honnête."""
import time

import pytest
from fastapi import HTTPException

from api import server
from src import mailer
from src.auth import AuthStore

SECRET = "super-secret-auth-key-for-tests-123456"


@pytest.fixture()
def store(tmp_path, monkeypatch):
    monkeypatch.setenv("AUTH_SECRET", SECRET)
    s = AuthStore(db_path=str(tmp_path / "auth.db"))
    s.register("amina@example.td", "AncienMotDePasse1!", "Amina")
    return s


def test_reset_token_changes_password_once(store):
    token, email = store.create_password_reset_token("Amina@Example.td", secret=SECRET)
    assert email == "amina@example.td"

    store.reset_password(token, "NouveauMotDePasse2!", secret=SECRET)
    assert store.authenticate("amina@example.td", "NouveauMotDePasse2!")["email"] == "amina@example.td"
    with pytest.raises(PermissionError):
        store.authenticate("amina@example.td", "AncienMotDePasse1!")

    # Usage unique : le même lien ne fonctionne plus.
    with pytest.raises(PermissionError, match="invalide ou a expiré"):
        store.reset_password(token, "EncoreUnAutre3!", secret=SECRET)


def test_reset_invalidates_existing_sessions(store):
    user = store.authenticate("amina@example.td", "AncienMotDePasse1!")
    session = store.issue_session(user, secret=SECRET)
    assert store.verify_session_token(session["token"]) is not None

    token, _ = store.create_password_reset_token("amina@example.td", secret=SECRET)
    time.sleep(1.1)  # tokens_valid_after est en secondes
    store.reset_password(token, "NouveauMotDePasse2!", secret=SECRET)
    assert store.is_token_stale(session["token"], user["user_id"]) is True


def test_unknown_or_invalid_email_yields_no_token(store):
    assert store.create_password_reset_token("inconnu@example.td", secret=SECRET) is None
    assert store.create_password_reset_token("pas-un-email", secret=SECRET) is None


def test_tampered_expired_and_wrong_secret_tokens_are_rejected(store):
    token, _ = store.create_password_reset_token("amina@example.td", secret=SECRET)
    user_id, expires, fingerprint, signature = token.split(".")

    for bad in (
        token[:-1] + ("0" if token[-1] != "0" else "1"),
        f"{user_id}.{int(expires) + 999999}.{fingerprint}.{signature}",
        "n.importe.quoi",
        "",
    ):
        with pytest.raises(PermissionError):
            store.reset_password(bad, "NouveauMotDePasse2!", secret=SECRET)
    with pytest.raises(PermissionError):
        store.reset_password(token, "NouveauMotDePasse2!", secret="un-autre-secret-de-plus-de-16-car")

    old_ttl = AuthStore.PASSWORD_RESET_TTL_SECONDS
    try:
        AuthStore.PASSWORD_RESET_TTL_SECONDS = -5
        expired, _ = store.create_password_reset_token("amina@example.td", secret=SECRET)
    finally:
        AuthStore.PASSWORD_RESET_TTL_SECONDS = old_ttl
    with pytest.raises(PermissionError, match="invalide ou a expiré"):
        store.reset_password(expired, "NouveauMotDePasse2!", secret=SECRET)


def test_weak_new_password_is_refused_and_token_stays_usable(store):
    token, _ = store.create_password_reset_token("amina@example.td", secret=SECRET)
    with pytest.raises(ValueError):
        store.reset_password(token, "court", secret=SECRET)
    store.reset_password(token, "NouveauMotDePasse2!", secret=SECRET)


def test_forgot_endpoint_is_honest_when_mail_is_not_configured(store, monkeypatch):
    monkeypatch.delenv("RESEND_API_KEY", raising=False)
    monkeypatch.delenv("MAIL_FROM", raising=False)
    with pytest.raises(HTTPException) as exc:
        server.auth_forgot_password_endpoint(server.AuthForgotPasswordRequest(email="amina@example.td"), auth_store=store)
    assert exc.value.status_code == 503
    assert "pas disponible" in exc.value.detail


def test_forgot_endpoint_never_reveals_whether_account_exists(store, monkeypatch):
    monkeypatch.setenv("RESEND_API_KEY", "re_test")
    monkeypatch.setenv("MAIL_FROM", "FreeData <no-reply@example.td>")
    sent = []
    monkeypatch.setattr(server, "send_password_reset_email", lambda to, token, ttl_minutes, lang="fr": sent.append(to) or True)

    known = server.auth_forgot_password_endpoint(server.AuthForgotPasswordRequest(email="amina@example.td"), auth_store=store)
    unknown = server.auth_forgot_password_endpoint(server.AuthForgotPasswordRequest(email="fantome@example.td"), auth_store=store)
    assert known == unknown == {"sent": True}
    assert sent == ["amina@example.td"]


def test_reset_endpoint_roundtrip_and_errors(store):
    token, _ = store.create_password_reset_token("amina@example.td", secret=SECRET)
    assert server.auth_reset_password_endpoint(
        server.AuthResetPasswordRequest(token=token, new_password="NouveauMotDePasse2!"), auth_store=store
    ) == {"reset": True}
    with pytest.raises(HTTPException) as exc:
        server.auth_reset_password_endpoint(
            server.AuthResetPasswordRequest(token=token, new_password="NouveauMotDePasse2!"), auth_store=store
        )
    assert exc.value.status_code == 400


def test_mailer_builds_link_and_skips_when_unconfigured(monkeypatch):
    monkeypatch.delenv("RESEND_API_KEY", raising=False)
    monkeypatch.delenv("MAIL_FROM", raising=False)
    monkeypatch.setenv("APP_PUBLIC_URL", "https://app.example.td/")
    assert mailer.mail_configured() is False
    assert mailer.send_password_reset_email("a@b.td", "tok", ttl_minutes=30) is False
    assert mailer.build_reset_link("a.b+c") == "https://app.example.td/?reset_token=a.b%2Bc"
