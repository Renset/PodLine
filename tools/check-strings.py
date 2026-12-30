#!/usr/bin/env python3
"""Checks that every text of the app is in all three languages, with the same placeholders."""
import glob, re, sys

def swift_texts(src):
    """String literals with interpolations may contain quotes inside \\( ), so they are read by hand."""
    for m in re.finditer(r'(?:String\(localized: |\bText\(|\bButton\(|LabeledContent\(|accessibilityLabel\(|\.help\(|\brow\(|\bColorSlider\()"', src):
        i, out = m.end(), ""
        while src[i] != '"':
            if src.startswith("\\(", i):
                depth, i = 1, i + 2
                while depth: depth += {"(": 1, ")": -1}.get(src[i], 0); i += 1
                out += "%"; continue
            if src[i] == "\\": out += src[i:i + 2]; i += 2; continue
            out += src[i]; i += 1
        yield out

plain = lambda s: re.sub(r"%(?:\d\$)?(?:@|lld)", "%", s)
used = {t for f in glob.glob("Sources/*.swift") for t in swift_texts(open(f).read())} - {"+%"}
ok = True
for lang in ("en", "es", "ru"):
    rows = re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', open(f"Resources/{lang}.lproj/Localizable.strings").read(), re.M)
    have = {plain(k) for k, _ in rows}
    for t in sorted(used - have): ok = False; print(lang, "missing:", t)
    for t in sorted(have - used): ok = False; print(lang, "not used:", t)
    for k, v in rows:
        if sorted(re.findall(r"@|lld", k.replace("%", " %"))) != sorted(re.findall(r"@|lld", v)) and "%" in k: ok = False; print(lang, "placeholders differ:", k)
print("texts:", len(used), "OK" if ok else "FAILED"); sys.exit(not ok)
