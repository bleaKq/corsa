"""Every localized string literal in ios/Corsa has a catalog entry translated to ru, sr and sr-Latn."""
import glob, json, re, sys

root = sys.argv[1] if len(sys.argv) > 1 else "ios/Corsa"
cat = json.load(open(f"{root}/Localizable.xcstrings", encoding="utf-8"))["strings"]
src = "".join(open(f, encoding="utf-8").read() for f in glob.glob(f"{root}/*.swift"))
pat = r'(?:Text|Section|Label|Tab|Button|ContentUnavailableView|LabeledContent|navigationTitle)\(\s*"([^"]*)"'
used = {re.sub(r"\\\(\w+\)", "%lld", m) for m in re.findall(pat, src)}
missing = sorted(u for u in used if u not in cat)
untranslated = sorted(k for k, v in cat.items() if set(v.get("localizations", {})) < {"ru", "sr", "sr-Latn"})
print("used:", len(used), "missing:", missing, "untranslated:", untranslated)
sys.exit(1 if missing or untranslated else 0)
