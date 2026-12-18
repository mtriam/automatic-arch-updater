#!/usr/bin/env python3
"""Checks the tray gettext catalogs and their runtime lookup."""

import ast
import os
import re
import runpy
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PO_DIR = ROOT / "po"
SOURCE = ROOT / "src" / "aau-tray"
PLACEHOLDER = re.compile(r"\{([a-zA-Z_][a-zA-Z0-9_]*)\}")


def catalog_entries(path):
    entries = {}
    current_id = None
    current_field = None
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("msgid "):
            current_id = ast.literal_eval(line[len("msgid "):])
            current_field = "msgid"
            entries.setdefault(current_id, ["", ""])
        elif line.startswith("msgstr "):
            value = ast.literal_eval(line[len("msgstr "):])
            entries[current_id][1] = value
            current_field = "msgstr"
        elif line.startswith('"') and current_id is not None and current_field:
            entries[current_id][0 if current_field == "msgid" else 1] += ast.literal_eval(line)
        elif not line:
            current_field = None
    return {msgid: msgstr for msgid, (_, msgstr) in entries.items()}


def source_messages():
    tree = ast.parse(SOURCE.read_text(encoding="utf-8"), filename=str(SOURCE))
    result = set()
    for node in ast.walk(tree):
        if (isinstance(node, ast.Call) and isinstance(node.func, ast.Name)
                and node.func.id in {"_", "N_"} and node.args
                and isinstance(node.args[0], ast.Constant)
                and isinstance(node.args[0].value, str)):
            result.add(node.args[0].value)
    return result


def placeholders(text):
    return set(PLACEHOLDER.findall(text))


def main():
    template = catalog_entries(PO_DIR / "aau.pot")
    expected = source_messages()
    assert set(template) - {""} == expected, "POT does not match translatable source strings"

    catalogs = {}
    for path in sorted(PO_DIR.glob("*.po")):
        entries = catalog_entries(path)
        lang = path.stem
        assert set(entries) == set(template), f"{path.name}: catalog entries differ from POT"
        assert entries[""], f"{path.name}: missing gettext header"
        for msgid, translation in entries.items():
            if msgid:
                assert translation, f"{path.name}: untranslated string: {msgid}"
                assert placeholders(msgid) == placeholders(translation), (
                    f"{path.name}: placeholder mismatch for {msgid}"
                )
        catalogs[lang] = entries

    assert set(catalogs) == {
        "ar", "be", "ca", "cs", "de", "es", "fr", "gl", "he", "hu", "id", "it", "ja",
        "ko", "ku", "nl", "nn", "pl", "pt", "ru", "sv", "tr", "uk", "vi", "zh_CN", "zh_TW",
    }, "unexpected set of catalogs"

    with tempfile.TemporaryDirectory(prefix="aau-i18n-") as temp:
        locale_root = Path(temp)
        for lang in catalogs:
            output = locale_root / lang / "LC_MESSAGES" / "aau.mo"
            output.parent.mkdir(parents=True)
            subprocess.run(
                ["msgfmt", "-c", "-o", str(output), str(PO_DIR / f"{lang}.po")],
                check=True,
            )
            os.environ["AAU_LOCALE_DIR"] = str(locale_root)
            os.environ["AAU_LANG"] = lang
            tray = runpy.run_path(str(SOURCE))
            assert tray["_"]("Start auto updates") == {
                "de": "Automatische Updates starten",
                "fr": "Démarrer les mises à jour automatiques",
                "pl": "Włącz automatyczne aktualizacje",
                "es": "Iniciar actualizaciones automáticas",
                "pt": "Ativar atualizações automáticas",
                "it": "Avvia aggiornamenti automatici",
                "tr": "Otomatik güncellemeleri başlat",
                "cs": "Spustit automatické aktualizace",
                "zh_CN": "启动自动更新",
                "hu": "Automatikus frissítések indítása",
                "ja": "自動更新を開始",
                "nl": "Automatische updates starten",
                "ru": "Запустить автообновления",
                "uk": "Запустити автооновлення",
                "ko": "자동 업데이트 시작",
                "sv": "Starta automatiska uppdateringar",
                "id": "Mulai pembaruan otomatis",
                "zh_TW": "啟動自動更新",
                "ar": "بدء التحديثات التلقائية",
                "vi": "Bắt đầu cập nhật tự động",
                "be": "Запусціць аўтаабнаўленні",
                "ca": "Inicia les actualitzacions automàtiques",
                "he": "התחל עדכונים אוטומטיים",
                "gl": "Iniciar as actualizacións automáticas",
                "ku": "Rojanekirinên xweber dest pê bike",
                "nn": "Start automatiske oppdateringar",
            }[lang]

    # Keep locale selection independent of the host running the test suite.
    os.environ["AAU_LANG"] = "C"
    tray = runpy.run_path(str(SOURCE))
    assert tray["_"]("Start auto updates") == "Start auto updates"
    choose = tray["ui_languages"]
    assert choose({"LC_ALL": "C", "LANGUAGE": "pl:de"}) == []
    assert choose({"LC_MESSAGES": "de_DE.UTF-8"}) == ["de_DE", "de"]
    assert choose({"LANG": "en_US.UTF-8", "LANGUAGE": "pl:de"}) == [
        "pl", "de", "en_US", "en"
    ]
    assert choose({"AAU_LANG": "fr_CA.UTF-8", "LANG": "de"}) == ["fr_CA", "fr"]
    assert choose({"AAU_LANG": "C"}) == []
    print(f"i18n: {len(expected)} strings, {len(catalogs)} catalogs")


if __name__ == "__main__":
    main()
