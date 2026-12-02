"""Every localized string literal in ios/Corsa has a catalog entry translated to ru, sr and sr-Latn."""
import glob, json, re, sys

root = sys.argv[1] if len(sys.argv) > 1 else "ios/Corsa"
cat = json.load(open(f"{root}/Localizable.xcstrings", encoding="utf-8"))["strings"]
src = "".join(open(f, encoding="utf-8").read() for f in glob.glob(f"{root}/*.swift"))
pat = r'(?:Text|TextField|Picker|SheetHeader|Section|Label|Tab|Button|ContentUnavailableView|LabeledContent|navigationTitle)\(\s*"([^"]*)"|case \.\w+: "([^"]*)"'
used = {re.sub(r"\\\(\w+\)", "%lld", a or b) for a, b in re.findall(pat, src)}
used = {u for u in used if not re.fullmatch(r"[a-z0-9.]+", u)}  # SF Symbol names (UI text always starts with a capital)
missing = sorted(u for u in used if u not in cat)
untranslated = sorted(k for k, v in cat.items() if set(v.get("localizations", {})) < {"ru", "sr", "sr-Latn"})
unused = sorted(k for k in cat if k not in used)
print("used:", len(used), "missing:", missing, "untranslated:", untranslated, "unused:", unused)
sys.exit(1 if missing or untranslated else 0)
