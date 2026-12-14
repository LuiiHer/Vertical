#!/usr/bin/env python3
"""Check bundled localization keys and flag unlocalized UI literals."""
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from collections import Counter

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ("en", "es")
STRING = r'"((?:\\.|[^"\\])*)"'
TABLE_ENTRY = re.compile(rf'^\s*{STRING}\s*=\s*{STRING}\s*;', re.MULTILINE)
TR_CALL = re.compile(rf'(?<!\w)tr\(\s*{STRING}')
UI_LITERAL = re.compile(
    r'(?:\b(?:Text|Label|Button|Picker|SecureField|TextField|Toggle|Menu|Section|GroupBox|'
    r'ContentUnavailableView|choice|prefChoice)\(\s*|'
    r'\.(?:help|accessibilityLabel|accessibilityHint|navigationTitle|setAccessibilityLabel)\(\s*|'
    r'\b(?:messageText|informativeText|placeholderString|toolTip|accessibilityDescription)\s*[:=]\s*)'
    + STRING
)
UI_LITERAL_EXCEPTIONS = {
    "", "• ", "|", "✕", "HEX", "URL", "https://…", "https://chromewebstore.google.com/detail/...",
    "vertical://space", "Vertical", "Vertical Alpha", "WKWebView / WebKit2 macOS 14+", r"v\(ext.version)",
}
FORMAT = re.compile(r'%(?:(\d+)\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(?:hh|ll|[hlLzjt])?([@diuoxXfFeEgGaAcs%])')


def parse(raw):
    return json.loads(f'"{raw}"')


def signature(value):
    positions = {}
    index = 0
    for match in FORMAT.finditer(value):
        if match[2] == "%":
            continue
        index += 1
        positions[int(match[1] or index)] = match[2]
    return positions


def main():
    errors = []
    strings, plurals = {}, {}
    for lang in LANGUAGES:
        directory = ROOT / "Resources" / f"{lang}.lproj"
        path = directory / "Localizable.strings"
        entries = TABLE_ENTRY.findall(path.read_text())
        repeated = [key for key, count in Counter(parse(entry[0]) for entry in entries).items() if count > 1]
        errors.extend(f"{lang}: duplicate key {key!r}" for key in repeated)
        strings[lang] = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))
        plurals[lang] = plistlib.loads((directory / "Localizable.stringsdict").read_bytes())
        errors.extend(f"{lang}: key in both resources {key!r}" for key in strings[lang].keys() & plurals[lang].keys())

    base, spanish = LANGUAGES
    for lang in LANGUAGES:
        other = spanish if lang == base else base
        errors.extend(f"{lang}: missing key {key!r}" for key in sorted(strings[other].keys() - strings[lang].keys()))
        errors.extend(f"{lang}: missing plural {key!r}" for key in sorted(plurals[other].keys() - plurals[lang].keys()))
        for key, group in plurals[lang].items():
            rules = group.get("count", {})
            if (group.get("NSStringLocalizedFormatKey") != "%#@count@" or
                rules.get("NSStringFormatSpecTypeKey") != "NSStringPluralRuleType" or
                rules.get("NSStringFormatValueTypeKey") != "d" or
                any(signature(rules.get(form, "")) != {1: "d"} for form in ("one", "other"))):
                errors.append(f"{lang}: invalid count forms for {key!r}")
    for key in strings[base].keys() & strings[spanish].keys():
        if signature(strings[base][key]) != signature(strings[spanish][key]):
            errors.append(f"format arguments differ for {key!r}")

    used = set()
    for path in sorted((ROOT / "Sources/Vertical").rglob("*.swift")):
        source = path.read_text()
        used.update(parse(match[1]) for match in TR_CALL.finditer(source))
        for idx, line in enumerate(source.splitlines(), 1):
            if line.lstrip().startswith("//"):
                continue
            for literal in UI_LITERAL.findall(line):
                if literal not in UI_LITERAL_EXCEPTIONS:
                    errors.append(f"{path.relative_to(ROOT)}:{idx}: localize UI literal {literal!r}")
    keys = strings[base].keys() | plurals[base].keys()
    errors.extend(f"missing resource key {key!r}" for key in sorted(used - keys))

    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"Localization OK: {len(used)} source keys, {len(keys)} resource keys per language, "
          f"{len(plurals[base])} plural keys")
    return 0


if __name__ == "__main__":
    sys.exit(main())
