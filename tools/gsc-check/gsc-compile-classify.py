"""Sort the failures of the real GSC compile (tools\\era\\check-gsc-compile.ps1) and gate on them.

    F:\\hmw-workspace\\tools\\python\\python.exe tools\\gsc-check\\gsc-compile-classify.py --tsv <tsv> --work <dir>

Why: gsc-tool compiles our .gsc with the stock H1 builtin tables and its own parser, so a few of its
failures are NOT faults of ours. Before this, 48 of 394 files failed and nobody could tell a real
fault (survival_dogs.gsc stopped every match, 25 Dec) from the noise. Every failure is now sorted
into one of these classes, and only a "real" one - or one that is not on the known list - is red:

  tool:replacefunc        the token is `replacefunc`. gsc-tool has no support for it (no mention in
                          its source), the game's compiler and HMW's own shipped scripts use it
                          (F:\\cod-gsc-source\\HMW-GSC\\scripts\\mp\\bot_patches.gsc).
  tool:client-builtin     the token is a function the CLIENT registers (gsc::function::add in src\\).
                          gsc-tool's H1 table is the stock game's, so mwx_test_log / mwx_event /
                          mwx_movespeedscale and friends are unknown to it.
  tool:transitive-include the token is defined in a .gsc that is reachable through the file's
                          #include chain, but not through its DIRECT includes. gsc-tool resolves a
                          bare call against the direct includes only (compiler.cpp: is_includecall).
  reference               the error is inside a reference source (F:\\cod-gsc-source\\*), not in our
                          files: the dump of _createfx.gsc lost a backslash (line 1458), so every
                          maps/createfx/*_fx.gsc fails while the game's own copy compiles.
  unloaded                our file, but no loaded script includes or calls it - a compile error there
                          cannot reach a match (kept visible, still has to be on the known list).
  real                    our file, a token that resolves in the game: it fails there too. Never
                          allowed on the known list.

The known list (tools\\gsc-check\\gsc-compile-known.txt) is `file<TAB>class` with an optional `# why`.
A new failure is red; an entry whose class no longer matches is red (the reason changed); an entry for
a file that now compiles is only a note (remove it).
"""
import argparse
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# every .gsc in these dirs is loaded on every match start (src\client\component\gsc\script_loading.cpp:
# load_scripts over scripts/mp, scripts/mp_patches, scripts/vlobby_patches - disk and zone)
ALWAYS_LOADED = ("scripts/mp/", "scripts/mp_patches/", "scripts/vlobby_patches/")

LOCATION = re.compile(r"([A-Za-z0-9_][A-Za-z0-9_\\/\.\-]*):(\d+):(\d+):")
INCLUDE = re.compile(r"(?m)^\s*#include\s+([A-Za-z0-9_\\/]+)")
# a definition ends with "{" (same line or the next) - a call ends with ";" and must not count
DEFINITION = re.compile(r"(?m)^[ \t]*(?:function[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\([^)\n]*\)[ \t]*(?:\{|$)")
# a definition whose "{" is on the next line
DEFINITION_NEXT_LINE = re.compile(r"(?m)^[ \t]*(?:function[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\([^)\n]*\)[ \t]*\r?\n[ \t]*\{")
CALL_PATH = re.compile(r"([A-Za-z0-9_][A-Za-z0-9_\\/]*)::[A-Za-z0-9_]+\s*\(")
COMMENT = re.compile(r"(?m)//.*$")


def read(path):
    with open(path, "r", encoding="utf-8-sig", errors="replace") as handle:
        return handle.read()


def clean(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return COMMENT.sub("", text)


def normalize(name):
    """A script name without extension and with forward slashes (compiler messages carry both)."""
    name = name.replace("\\", "/").lstrip("/")
    if name.lower().endswith(".gsc"):
        name = name[:-4]
    return name


class Work:
    """The assembled include roots of one compile run (work dir = H1 + HMW + our data/mwx)."""

    def __init__(self, root, work):
        self.root = root
        self.work = work
        self.functions = {}
        self.includes = {}
        self.texts = {}

    def path(self, relative):
        relative = normalize(relative)
        for candidate in (os.path.join(self.work, relative + ".gsc"),
                          os.path.join(self.work, "mwx", relative + ".gsc")):
            if os.path.isfile(candidate):
                return candidate
        return None

    def text(self, relative):
        relative = normalize(relative)
        if relative not in self.texts:
            path = self.path(relative)
            self.texts[relative] = clean(read(path)) if path else ""
        return self.texts[relative]

    def defined(self, relative):
        relative = normalize(relative)
        if relative not in self.functions:
            text = self.text(relative)
            self.functions[relative] = set(DEFINITION.findall(text)) | set(DEFINITION_NEXT_LINE.findall(text))
        return self.functions[relative]

    def direct_includes(self, relative):
        relative = normalize(relative)
        if relative not in self.includes:
            self.includes[relative] = [normalize(name) for name in INCLUDE.findall(self.text(relative))]
        return self.includes[relative]

    def closure(self, relative):
        """Every file reachable through the #include chain (the game's own view), plus the start."""
        seen = set()
        stack = [normalize(relative)]
        while stack:
            current = stack.pop()
            if current in seen:
                continue
            seen.add(current)
            for name in self.direct_includes(current):
                if self.path(name) and name not in seen:
                    stack.append(name)
        return seen

    def reachable_functions(self, relative):
        names = set()
        for name in self.closure(relative):
            names |= self.defined(name)
        return names

    def is_ours(self, relative):
        relative = normalize(relative)
        return os.path.isfile(os.path.join(self.root, "data", "mwx", relative + ".gsc"))


def client_builtins(root):
    """Every name the client registers as a GSC function (gsc::function::add) or method."""
    names = set()
    for pattern in ("**/*.cpp", "**/*.hpp"):
        for path in glob.glob(os.path.join(root, "src", pattern), recursive=True):
            text = read(path)
            names.update(re.findall(r'gsc::function::add\("([A-Za-z0-9_]+)"', text))
            names.update(re.findall(r'gsc::method::add\("([A-Za-z0-9_]+)"', text))
    return names


def loaded_set(root, work):
    """Files a match can reach: the always-loaded dirs, every gametype and map script, the tests of
    tests.json, plus everything they #include or call by path (the engine loads those too)."""
    loaded = set()
    for relative in ALWAYS_LOADED:
        for path in glob.glob(os.path.join(root, "data", "mwx", relative + "*.gsc")):
            loaded.add(normalize(os.path.relpath(path, os.path.join(root, "data", "mwx"))))
    for pattern in ("maps/mp/gametypes/*.gsc", "maps/mp/*.gsc", "tests/*.gsc"):
        for path in glob.glob(os.path.join(root, "data", "mwx", pattern)):
            loaded.add(normalize(os.path.relpath(path, os.path.join(root, "data", "mwx"))))

    # a far call (`path::function`) makes the engine load that script as well
    stack = list(loaded)
    while stack:
        current = stack.pop()
        text = work.text(current)
        for name in CALL_PATH.findall(text) + INCLUDE.findall(text):
            name = normalize(name)
            if name in loaded or not work.path(name):
                continue
            loaded.add(name)
            stack.append(name)
    return loaded


def classify(work, root, builtins, loaded, relative, message):
    """The class of one failing file (see the module docstring)."""
    matches = LOCATION.findall(message)
    if not matches:
        return "real", "no location in the message"

    # the innermost location is the last one in the message
    name, line, column = matches[-1]
    name = normalize(name)

    if not work.is_ours(name):
        return "reference", "the error is in a reference source (%s), not in our files" % name

    # the identifier the compiler stopped at
    text = read(os.path.join(root, "data", "mwx", name + ".gsc"))
    lines = text.splitlines()
    index = int(line) - 1
    token = ""
    if 0 <= index < len(lines):
        token = re.match(r"[A-Za-z_][A-Za-z0-9_]*", lines[index][int(column) - 1:].lstrip())
        token = token.group(0) if token else ""

    if token == "replacefunc":
        return "tool:replacefunc", "gsc-tool has no replacefunc (the game and HMW's own scripts use it)"
    if token and token in builtins:
        return "tool:client-builtin", "%s is registered by the client, not in gsc-tool's H1 table" % token

    # a bare call that only the transitive include chain defines
    if token and token not in work.defined(relative):
        direct = set()
        for include in work.direct_includes(relative):
            direct |= work.defined(include)
        if token not in direct and token in work.reachable_functions(relative):
            return ("tool:transitive-include",
                    "%s is defined in an #include of an #include; gsc-tool checks direct includes only"
                    % token)

    if normalize(relative) not in loaded:
        return "unloaded", "no loaded script includes or calls it"

    return "real", "the game's compiler fails here too (token '%s')" % (token or "?")


def read_known(path):
    known = {}
    if not os.path.isfile(path):
        return known
    for line in read(path).splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split("\t")
        if len(parts) < 2:
            parts = line.split(None, 1)
        known[normalize(parts[0])] = parts[1].strip() if len(parts) > 1 else ""
    return known


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=os.path.dirname(os.path.dirname(HERE)))
    parser.add_argument("--tsv", required=True)
    parser.add_argument("--work", required=True)
    parser.add_argument("--known", default=os.path.join(HERE, "gsc-compile-known.txt"))
    parser.add_argument("--write-known", action="store_true",
                        help="rewrite the known list from this run (only the tool/reference classes)")
    args = parser.parse_args()

    root = os.path.abspath(args.root)
    work = Work(root, args.work)
    builtins = client_builtins(root)
    loaded = loaded_set(root, work)

    failures = []
    passed = 0
    for line in read(args.tsv).splitlines():
        if line.startswith("#") or not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        relative, state, message = parts[0], parts[1], "\t".join(parts[2:])
        if state != "FAIL":
            passed += 1
            continue
        kind, why = classify(work, root, builtins, loaded, relative, message)
        failures.append((normalize(relative), kind, why))

    if args.write_known:
        lines = ["# GSC compile: the failures of the real compiler that are NOT our faults (25 Dec 2026).",
                 "# file<TAB>class<TAB># why   - see tools\\gsc-check\\gsc-compile-classify.py for the classes.",
                 "# A new failure is red. An entry whose class changes is red. Remove an entry when the",
                 "# file compiles again. \"real\" never belongs here."]
        for relative, kind, why in sorted(failures):
            lines.append("%s\t%s\t# %s" % (relative, kind, why))
        with open(args.known, "w", encoding="utf-8", newline="\n") as handle:
            handle.write("\n".join(lines) + "\n")
        print("known list written: %s (%d entries)" % (args.known, len(failures)))
        return 0

    known = read_known(args.known)
    errors = []
    notes = []
    counts = {}
    for relative, kind, why in sorted(failures):
        counts[kind] = counts.get(kind, 0) + 1
        print("  %-28s %-22s %s" % (relative, kind, why))
        if kind == "real":
            errors.append("%s: REAL fault - %s" % (relative, why))
        elif relative not in known:
            errors.append("%s: %s, not on the known list (add it with its class, or fix it)" % (relative, kind))
        elif known[relative] != kind:
            errors.append("%s: known as \"%s\" but the class is \"%s\" - the reason changed, look at it"
                          % (relative, known[relative], kind))

    failing = {relative for relative, _, _ in failures}
    for relative in sorted(set(known) - failing):
        notes.append("%s is on the known list but compiles now - remove the entry" % relative)

    summary = ", ".join("%s %d" % (kind, count) for kind, count in sorted(counts.items())) or "none"
    print("compile: %d file(s) pass, %d fail (%s)" % (passed, len(failures), summary))
    for note in notes:
        print("  note: " + note)

    if errors:
        print("%d problem(s):" % len(errors))
        for error in errors:
            print("  " + error)
        return 1

    print("compile gate: every failure is a known one, no real fault")
    return 0


if __name__ == "__main__":
    sys.exit(main())
