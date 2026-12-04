"""Langue d'un rapport PDF : une seule langue par document (FR source, EN en option).

`_clean_pdf_text` passe par `localize` : les libellés fixes et les gabarits
composés sont traduits, les valeurs (nombres, noms saisis) restent intactes.
"""
from __future__ import annotations

import contextlib
import contextvars
import re
from typing import Iterator

from src.i18n import translate

_PDF_LANG: contextvars.ContextVar[str] = contextvars.ContextVar("pdf_lang", default="fr")


def current_pdf_lang() -> str:
    return _PDF_LANG.get()


@contextlib.contextmanager
def pdf_language(lang: str) -> Iterator[None]:
    token = _PDF_LANG.set("en" if lang == "en" else "fr")
    try:
        yield
    finally:
        _PDF_LANG.reset(token)


# Fragments français -> anglais, appliqués dans une chaîne composée (plus longs d'abord).
from src.reports.pdf_glossary import GLOSSARY  # noqa: E402

_SORTED = sorted(GLOSSARY.items(), key=lambda kv: len(kv[0]), reverse=True)


def localize(text: str, lang: str | None = None) -> str:
    """Traduit un texte de rapport selon la langue courante (identité en français)."""
    lang = lang or _PDF_LANG.get()
    if lang != "en" or not isinstance(text, str) or not text:
        return text
    whole = translate(text, "en")
    if whole != text:
        return whole
    out = text
    for fr, en in _SORTED:
        if fr in out:
            out = out.replace(fr, en)
    return out


from reportlab.platypus import Paragraph as _Paragraph  # noqa: E402


class LocalizedParagraph(_Paragraph):
    """Paragraph dont le texte est localisé selon la langue courante du rapport."""

    def __init__(self, text, style=None, *args, **kwargs):
        super().__init__(localize(text) if isinstance(text, str) else text, style, *args, **kwargs)
