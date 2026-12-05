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
_GLOSSARY_MAP = dict(_SORTED)


def _glossary_alt(fr: str) -> str:
    # Un mot isolé en minuscules ne doit pas matcher à l'intérieur d'un autre mot
    # (sinon « observe » retraite « observed » à la deuxième passe).
    rx = re.escape(fr)
    return rf"(?<![A-Za-zÀ-ÿ]){rx}(?![A-Za-zÀ-ÿ])" if re.fullmatch(r"[a-zà-ÿ]+", fr) else rx


_GLOSSARY_RX = re.compile("|".join(_glossary_alt(fr) for fr, _ in _SORTED))


def localize(text: str, lang: str | None = None) -> str:
    """Traduit un texte de rapport selon la langue courante (identité en français)."""
    lang = lang or _PDF_LANG.get()
    if lang != "en" or not isinstance(text, str) or not text:
        return text
    whole = translate(text, "en")
    if whole != text:
        return whole
    # Remplacement en une seule passe (plus long d'abord) : un terme déjà traduit n'est jamais retraité.
    return _GLOSSARY_RX.sub(lambda m: _GLOSSARY_MAP[m.group(0)], text)


from reportlab.platypus import Paragraph as _Paragraph  # noqa: E402


class LocalizedParagraph(_Paragraph):
    """Paragraph dont le texte est localisé selon la langue courante du rapport."""

    def __init__(self, text, style=None, *args, **kwargs):
        super().__init__(localize(text) if isinstance(text, str) else text, style, *args, **kwargs)
