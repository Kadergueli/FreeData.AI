"""Chaque texte français passé à tr('…') dans l'interface Flutter doit avoir une
traduction anglaise dans lib/l10n/en_strings.dart (sinon l'utilisateur anglophone
voit du français).

Les chaînes sans lettre (ex. « {v1} · {v2} ») n'ont pas besoin de traduction.
"""

from __future__ import annotations

import re
from pathlib import Path

LIB = Path(__file__).resolve().parents[1] / "frontend_flutter" / "lib"
_TR_CALL = re.compile(r"\btr\(\s*((?:'(?:[^'\\]|\\.)*'\s*)+)")
_PIECE = re.compile(r"'((?:[^'\\]|\\.)*)'")


def _literal(raw: str) -> str:
    return "".join(_PIECE.findall(raw))


def _en_keys() -> set[str]:
    src = (LIB / "l10n" / "en_strings.dart").read_text(encoding="utf-8")
    # Les clés longues sont découpées sur plusieurs lignes : on recolle.
    src = re.sub(r"'\s*\n\s*'", "", src)
    return {m.group(1) for m in _PIECE.finditer(src)}


def test_every_tr_literal_has_an_english_entry() -> None:
    known = _en_keys()
    missing: dict[str, str] = {}
    for path in LIB.rglob("*.dart"):
        if path.name == "en_strings.dart":
            continue
        text = path.read_text(encoding="utf-8")
        for match in _TR_CALL.finditer(text):
            key = _literal(match.group(1))
            if not re.search(r"[A-Za-zÀ-ÿ]{2,}", re.sub(r"\{v\d+\}", "", key)):
                continue
            if key not in known:
                missing.setdefault(key, path.name)
    assert not missing, "Textes sans traduction anglaise :\n" + "\n".join(
        f"- {name}: {key[:120]}" for key, name in sorted(missing.items())
    )
