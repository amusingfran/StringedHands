"""Build ReaderKit's bilingual tables with Command Line Tools alone."""
import json
import plistlib
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "app/Packages/ReaderCore/Sources/ReaderKit"
catalog = json.loads((root / "Resources/Localizable.xcstrings").read_text())["strings"]
for lang in ("en", "es"):
    folder = root / "Tables" / (lang + ".lproj")
    folder.mkdir(parents=True, exist_ok=True)
    strings, plurals = {}, {}
    for key, entry in catalog.items():
        data = entry["localizations"][lang]
        if "stringUnit" in data:
            strings[key] = data["stringUnit"]["value"]
        else:
            forms = data["variations"]["plural"]
            values = {k: v["stringUnit"]["value"] for k, v in forms.items()}
            assert all("%lld" in text for text in values.values())
            plurals[key] = {
                "NSStringLocalizedFormatKey": "%#@count@",
                "count": dict(NSStringFormatSpecTypeKey="NSStringPluralRuleType",
                              NSStringFormatValueTypeKey="lld", **values),
            }
    for ext, table in [("strings", strings), ("stringsdict", plurals)]:
        (folder / ("Localizable." + ext)).write_bytes(plistlib.dumps(table))
