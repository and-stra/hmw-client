"""Our mode strings as `localize` assets in mwx_ui (R2/F10, 6 Dec 2026).

H1 resolves a compiled `&"KEY"` ref by finding a localize asset *named* KEY in a loaded zone
(x64-zt's `localize::parse` reads `zonetool\\<zone>\\localizedstrings\\<KEY>` as the text). The C++
`localized_strings::override` map only covers the `Engine.Localize(char*)` path, which is why the
All or Nothing hint stayed raw in the HUD.

mwx_ui is a startup zone, so the strings cost no extra fastfile (the 9-zone limit, ZL-4).

    python tools\\zone\\gen-strings.py            # dry run: count + the first keys
    python tools\\zone\\gen-strings.py --write    # writes zone_source\\mwx_ui\\strings.txt and
                                                 # zonetool\\mwx_ui\\localizedstrings\\<KEY>

Then `powershell -File tools\\zone\\repack.ps1 -Zone mwx_ui -NoDump` (the `loadscreens` part picks
the keys up through its `extraFile`).

Keys: every OBJECTIVES_<ref>[_SCORE|_HINT] of our objectives[]/stock_objectives[] tables and every
`localized_strings::override("KEY", "text")` literal in the client source. A key that already exists
in a stock/HMW localize asset is skipped (our zone must not shadow it).
"""
import argparse
import io
import os
import re

GAME = r"F:\games\Call of Duty Modern Warfare ReRemastered".replace("ReRemastered", "Remastered")
CLIENT = r"F:\hmw-client"
GAMEMODES = os.path.join(CLIENT, "src", "client", "component", "gamemodes.cpp")
SRC_ROOT = os.path.join(CLIENT, "src", "client")
PART = os.path.join(GAME, "zone_source", "mwx_ui", "strings.csv")
ASSET_DIR = os.path.join(GAME, "zonetool", "mwx_ui", "localizedstrings")

OBJECTIVE_2 = re.compile(r'\{\s*"([a-z0-9_]+)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*\}')
OBJECTIVE_4 = re.compile(r'\{\s*"([a-z0-9_]+)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*\}')
OVERRIDE = re.compile(r'localized_strings::override\(\s*"([A-Z0-9_]+)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*\)')


def unescape(text):
    return text.replace('\\"', '"').replace("\\n", "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--client", default=CLIENT,
                    help="client source tree to scan (a worktree while a task runs there)")
    args = ap.parse_args()

    gamemodes = os.path.join(args.client, "src", "client", "component", "gamemodes.cpp")
    source = io.open(gamemodes, "r", encoding="utf-8", errors="replace").read()
    keys = {}

    # objectives[]: {ref, text} -> OBJECTIVES_<REF>, _SCORE, _HINT (the client registers all three)
    for ref, text in OBJECTIVE_2.findall(source):
        value = unescape(text)
        for suffix in ("", "_SCORE", "_HINT"):
            keys["OBJECTIVES_%s%s" % (ref.upper(), suffix)] = value
    for ref, text, score, hint in OBJECTIVE_4.findall(source):
        keys["OBJECTIVES_%s" % ref.upper()] = unescape(text)
        keys["OBJECTIVES_%s_SCORE" % ref.upper()] = unescape(score)
        keys["OBJECTIVES_%s_HINT" % ref.upper()] = unescape(hint)

    # every literal override in the client source
    for dirpath, _dirnames, filenames in os.walk(os.path.join(args.client, "src", "client")):
        for fn in filenames:
            if not fn.endswith((".cpp", ".hpp")):
                continue
            text = io.open(os.path.join(dirpath, fn), "r", encoding="utf-8", errors="replace").read()
            for key, value in OVERRIDE.findall(text):
                keys.setdefault(key, unescape(value))

    # F1/F3 (6 Dec): weapon display-name keys our defs use that no localize asset has (the HUD then
    # shows garbage, e.g. UI_MP/SCRIPTMENUS/.MENU). One `KEY=text` per line in the extra file.
    extra_keys = {}
    extra = os.path.join(args.client, "tools", "zone", "strings-extra.txt")
    if os.path.exists(extra):
        for line in io.open(extra, "r", encoding="utf-8", errors="replace"):
            line = line.split("#", 1)[0].strip()
            if not line or "=" not in line:
                continue
            key, value = line.split("=", 1)
            extra_keys[key.strip()] = value.strip()
            keys[key.strip()] = value.strip()

    print("%d keys" % len(keys))

    # only the keys nothing defines yet: an existing key must not be shadowed by our zone
    known = set()
    stock = r"F:\refs\binaries\h1_dump\h1_dump\localize.json"
    if os.path.exists(stock):
        import json
        known.update(json.load(open(stock, encoding="utf-8", errors="replace")))
    for root in (os.path.join(GAME, "dump"), r"F:\hmw-workspace\work\dump"):
        if not os.path.isdir(root):
            continue
        for dirpath, _dirnames, _filenames in os.walk(root):
            if os.path.basename(dirpath) == "localizedstrings":
                for fn in os.listdir(dirpath):
                    known.add(os.path.splitext(fn)[0])
    missing = {k: v for k, v in keys.items() if (k in extra_keys) or (k not in known and (k.startswith("OBJECTIVES_") or k.startswith("MWX_") or k.startswith("WEAPON_") or k.startswith("MPUI_")))}
    print("%d keys already exist (skipped), %d to add" % (len(keys) - len(missing), len(missing)))
    keys = missing
    for key in sorted(keys)[:12]:
        print("  %-40s %s" % (key, keys[key][:60]))
    if not args.write:
        return

    os.makedirs(os.path.dirname(PART), exist_ok=True)
    os.makedirs(ASSET_DIR, exist_ok=True)
    with io.open(PART, "w", encoding="utf-8", newline="\r\n") as f:
        f.write("// R2/F10: our mode strings as localize assets (built into mwx_ui, a startup zone).\n")
        for key in sorted(keys):
            f.write("localize,%s\n" % key)
    for key, value in keys.items():
        with io.open(os.path.join(ASSET_DIR, key), "w", encoding="utf-8", newline="") as f:
            f.write(value)
    print("wrote", PART, "and", len(keys), "assets in", ASSET_DIR)
    with io.open(PART.replace(".csv", ".txt"), "w", encoding="utf-8", newline="\r\n") as f:
        for key in sorted(keys):
            f.write(key + "\n")


if __name__ == "__main__":
    main()
