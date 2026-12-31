"""Reads every text, build number and photo folder inside a finished APEX.app. Usage: python3 -I check-finished-app.py <APEX.app>"""
import collections, hashlib, pathlib, plistlib, re, sys

app = pathlib.Path(sys.argv[1])
assert (app / "Info.plist").exists(), "not a finished app"
FORMAT = re.compile(r"%(?:\d+\$)?[-+0#']*\d*(?:\.\d+)?(?:ll|l|h|q)?([@dDiuxXfFeEgGcsS])")
read, wrong, permissions, languages = 0, [], 0, collections.defaultdict(dict)
for path in sorted(app.rglob("*.strings")):
    table = plistlib.loads(path.read_bytes())
    bundle, language = path.parents[1].relative_to(app), path.parent.name.removesuffix(".lproj")
    plurals = path.with_suffix(".stringsdict")
    languages[bundle, path.name][language] = set(table) | (set(plistlib.loads(plurals.read_bytes())) if plurals.exists() else set())
    for key, text in table.items():
        read += 1
        name = f"{path.relative_to(app)}: {key[:80]!r}"
        if not isinstance(text, str) or not text.strip(): wrong.append(name + " is empty"); continue
        if key.endswith("UsageDescription"):
            permissions += 1
            if len(text) < 20 or text.rstrip()[-1] not in ".。" and language != "th": wrong.append(name + " is no sentence")
        elif path.name == "Localizable.strings":
            wanted, given = (sorted(FORMAT.findall(t.replace("%%", ""))) for t in (key, text))
            if wanted != given: wrong.append(f"{name} wants {wanted}, has {given}")
        if language == "de-CH" and "ß" in text: wrong.append(name + " has an ß")
for (bundle, table), found in languages.items():
    every = set().union(*(keys for language, keys in found.items() if language != "en"))
    for language, keys in found.items():
        if language != "en" and every - keys: wrong.append(f"{bundle}/{table} {language}: {len(every - keys)} missing, such as {sorted(every - keys)[0][:80]!r}")
print(f"{read} texts read, {permissions} of them permissions, wrong: {len(wrong)}")
print("\n".join(wrong[:20]))
for path in sorted([app / "Info.plist", *app.rglob("*.appex/Info.plist"), *app.glob("Watch/*.app/Info.plist")]):
    info = plistlib.loads(path.read_bytes())
    print(info["CFBundleShortVersionString"], info["CFBundleVersion"], path.parent.relative_to(app.parent))
for folder in ("meal-photos", "cook-photos"):
    print(folder, sum(1 for photo in (app / folder).rglob("*") if photo.is_file()))
for path in sorted((app / "cookbook").glob("*.json")): print(hashlib.md5(path.read_bytes()).hexdigest(), "cookbook/" + path.name)
sys.exit(bool(wrong))
