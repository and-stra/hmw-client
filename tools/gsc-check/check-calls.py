"""Two GSC call rules the compiler enforces and check-all.ps1's path check cannot see
(NIGHT3-MODES, 23 Dec 2026 - the two errors that stopped the Gridiron match from starting):

1. **method position** (`--methods`, diagnostic only): `obj name(args)` resolves only against the
   engine's method table (plus the client's own extensions) or a function defined in the same script.
   `player sethealth(x)` failed to load with "couldn't determine function call type" (H1 has no
   `sethealth`), and `elem setpoint(...)` had to become
   `elem maps\\mp\\gametypes\\_hud_util::setPoint(...)`. NOT part of the default run: the gsc-tool
   table is from another H1 build and misses names this client has (`giveperk`, `isjuggernaut`,
   `setextrascore0`, `giveandapplyloadout`, ...), so the list needs a hand-kept allowlist first.
2. **bare cross-file call** (default): `name(args)` resolves only inside the calling script (or an
   #include). `mwxgridironbotthrow(...)` from scripts/mp cannot resolve the function that lives in
   maps/mp/gametypes/gridiron.gsc - the caller must write the path. This one is provable offline and
   was what stopped the Gridiron bot script from loading.

Tables come from the repo's gsc-tool (deps/gsc-tool/src/gsc/engine/h1_meth.cpp, h1_func.cpp) and the
client's extensions (tools/gsc-check/main.cpp), so the check follows the compiler.

    python tools\\gsc-check\\check-calls.py [--root <repo>] [-v]
"""
import argparse
import os
import re
import sys

KEYWORDS = set("""
if else while for foreach switch case return wait notify endon thread childthread break continue
in do when default waittill waittill_any waittillmatch waittill_any_match waittillframeend
""".split())

TABLE = {
    "meth": r"deps\gsc-tool\src\gsc\engine\h1_meth.cpp",
    "func": r"deps\gsc-tool\src\gsc\engine\h1_func.cpp",
}


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


def builtin_names(root):
    """method + function names the H1 compiler knows, plus the client's extensions."""
    names = set()
    for rel in TABLE.values():
        path = os.path.join(root, rel)
        if not os.path.exists(path):
            continue
        for m in re.finditer(r'"([~A-Za-z0-9_]+)"', read(path)):
            names.add(m.group(1).lower())
    main = os.path.join(root, r"tools\gsc-check\main.cpp")
    if os.path.exists(main):
        text = read(main)
        for block in ("ext_funcs", "ext_meths"):
            m = re.search(block + r"\[\]\s*=\s*\{(.*?)\};", text, re.S)
            if m:
                for name in re.findall(r'"([A-Za-z0-9_]+)"', m.group(1)):
                    names.add(name.lower())
    return names


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    out = []
    for line in text.splitlines():
        # a // inside a string is not a comment; the string is blanked first
        body = re.sub(r'"[^"\n]*"', '""', line)
        cut = body.find("//")
        out.append(line[:cut] if cut >= 0 else line)
    return "\n".join(out)


def strip_strings(code):
    return re.sub(r'"[^"\n]*"', '""', code)


def defines(text):
    return {n.lower() for n in re.findall(r"(?m)^([A-Za-z_]\w*)\s*\(", text)}


def includes(text, root):
    """functions the file gets from #include (they count as local)."""
    names = set()
    for inc in re.findall(r'(?m)^\s*#include\s+([^\s;]+)', text):
        rel = inc.replace("\\", "/")
        for base in (os.path.join(root, "data", "mwx"), os.path.join(root, "data")):
            path = os.path.join(base, rel + ".gsc")
            if os.path.exists(path):
                names |= defines(read(path))
                break
    return names


def reference_names(root):
    """every identifier the reference GSC sources use (COD-GSC-Source/H1-GSC + HMW-GSC).

    The gsc-tool table is from another H1 build and misses names this client has (`giveperk`,
    `isjuggernaut`, `setextrascore0`, ...). A method name that appears in *neither* the table nor the
    reference sources is the `sethealth` class: the game cannot resolve it and the script fails to
    load. That pairing is what makes the method rule usable without an allowlist.
    """
    names = set()
    parent = os.path.dirname(os.path.abspath(root))
    for folder in ("H1-GSC", "HMW-GSC"):
        base = os.path.join(parent, "COD-GSC-Source", folder)
        if not os.path.isdir(base):
            continue
        for dirpath, _, files in os.walk(base):
            for fn in files:
                if not fn.endswith(".gsc"):
                    continue
                for word in re.findall(r"[A-Za-z_]\w*", read(os.path.join(dirpath, fn))):
                    names.add(word.lower())
    return names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")))
    ap.add_argument("--no-methods", action="store_true",
                    help="skip the method-name rule (table + reference sources)")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()

    builtins = builtin_names(args.root)
    reference = reference_names(args.root)
    if args.verbose:
        print("builtins %d, reference identifiers %d" % (len(builtins), len(reference)))
    files = []
    for dirpath, _, names in os.walk(os.path.join(args.root, "data", "mwx")):
        for n in names:
            if n.endswith(".gsc"):
                files.append(os.path.join(dirpath, n))

    sources = {}
    for path in files:
        text = read(path)
        sources[path] = (strip_comments(text), defines(text) | includes(text, args.root))

    owner = {}
    for path, (_, defs) in sources.items():
        for name in defs:
            owner.setdefault(name, set()).add(path)

    problems = []
    for path, (code, local) in sources.items():
        rel = os.path.relpath(path, args.root)
        for no, line in enumerate(code.splitlines(), 1):
            body = strip_strings(line)
            # 1. method position: `obj name(` and `obj.name name(`
            if not args.no_methods:
                for m in re.finditer(r"([A-Za-z_][\w.]*)\s+([A-Za-z_]\w*)\s*\(", body):
                    obj, name = m.group(1), m.group(2).lower()
                    if obj in KEYWORDS or name in KEYWORDS:
                        continue
                    if name in builtins or name in local or name in reference:
                        continue
                    problems.append((rel, no, "method", m.group(2), line.strip()))
            # 2. bare cross-file call: name( that another of our scripts defines
            for m in re.finditer(r"(?<![\w:.])([A-Za-z_]\w*)\s*\(", body):
                name = m.group(1)
                low = name.lower()
                if low in KEYWORDS or low in local or low in builtins:
                    continue
                others = owner.get(low, set()) - {path}
                if not others:
                    continue
                problems.append((rel, no, "cross-file", name, line.strip()))

    for rel, no, kind, name, line in problems:
        print("%s:%d: %s call '%s' cannot resolve here: %s" % (rel, no, kind, name, line))
    if problems:
        print("%d problem(s)" % len(problems))
        return 1
    print("gsc calls: %d files, 0 unresolved method/cross-file calls" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
