#!/usr/bin/env python3
"""Проверка каталогов строк: у каждого ключа есть en, ru и uk с одинаковыми подстановками.

После scripts/build.sh сверяет ещё и то, что каждая строка из кода есть в каталоге.
"""
import json, pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
languages = ("en", "ru", "uk")
errors = []

def values(node):
    if "stringUnit" in node:
        yield node["stringUnit"]["value"]
    for forms in node.get("variations", {}).values():
        for form in forms.values():
            yield from values(form)

def placeholders(text):
    return sorted(re.findall(r"%(?:\d+\$)?(?:lld|lf|ld|d|@|f)|%%", text))

catalogs = {}
for name in ("Localizable", "InfoPlist"):
    catalogs[name] = json.loads((root / f"OneMore/Resources/{name}.xcstrings").read_text())["strings"]
    for key, entry in catalogs[name].items():
        texts = {lang: list(values(entry.get("localizations", {}).get(lang, {}))) for lang in languages}
        missing = [lang for lang in languages if not texts[lang] or not all(texts[lang])]
        if missing:
            errors.append(f"{name}: «{key}» нет перевода: {', '.join(missing)}")
            continue
        expected = placeholders(key)
        for lang in languages:
            for text in texts[lang]:
                if placeholders(text) != expected:
                    errors.append(f"{name}: «{key}» ({lang}) другие подстановки: {text}")

extracted = set()
for path in (root / "build/DerivedData/Build/Intermediates.noindex/OneMore.build").rglob("*.stringsdata"):
    for entries in json.loads(path.read_text()).get("tables", {}).values():
        extracted.update(entry["key"] for entry in entries)
# Только подстановки и знаки, переводить нечего.
for key in sorted(extracted - catalogs["Localizable"].keys()):
    if re.search(r"[^\W\d_]", re.sub(r"%(lld|lf|@)", "", key)) and key not in ("A: %@", "B: %@", "One More", "One More Player"):
        errors.append(f"в коде есть, в каталоге нет: «{key}»")

print("\n".join(errors))
print(f"Ключей: {sum(map(len, catalogs.values()))}, из кода: {len(extracted)}, ошибок: {len(errors)}")
sys.exit(1 if errors else 0)
