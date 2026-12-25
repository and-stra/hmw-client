"""Check the era roles the mode code asks for against data/mwx/eras/modes.json.

    F:\\hmw-workspace\\tools\\python\\python.exe tools\\modes\\check-modes.py

The rule this gate exists for (user, 25 Dec 2026): **the modes are the same for all eras** - one
list, same rules, same scripts; only the guns / items a mode hands out come from the era.

Fails when
  1. a mode is hidden in an era (the only allowed entry is the documented hmw exception, dd),
  2. a mode of the one list misses a role its code needs in some era (the mode would not run there),
  3. a capability role (a question about what the era loads, not about a mode's items) is not
     answered in every era,
  4. a mode script compares mwx_era::name() with an era name - the era's data answers, never a name,
  5. a mode asks mwx_era::role("x") / mwx_era::list("...") that era hmw does not answer (era hmw =
     no difference would break),
  6. the generated readers disagree with modes.json (run tools\\era\\gen-era.py),
  7. an era table uses a gun class the generator does not emit,
  8. a fragment is not in the loader's shape ({"eras": {...}} or {"<era>": {...}}).
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MODES = os.path.join(ROOT, "data", "mwx", "eras", "modes.json")
GSC = os.path.join(ROOT, "data", "mwx", "scripts", "mp", "mwx_era.gsc")
LUA = os.path.join(ROOT, "data", "mwx", "ui_scripts", "era", "__init__.lua")

# which mode needs which roles (a mode of the one list must have all of them in every era)
MODE_ROLES = {
    "aon": ["aon_weapon", "aon_lethal"],
    "oic": ["oic_weapon"],
    "infect": ["infect_primary", "infect_secondary", "infect_lethal", "infect_tactical",
               "infect_first_primary", "infect_melee", "infect_knife"],
    "hunted": ["hunted_pistol", "hunted_knife", "hunted_melee", "hunted_crate"],
    "sas": ["sas_crossbow", "sas_melee", "sas_throwing", "sas_fallback", "sas_pistol"],
    "gunfight": ["gunfight_melee", "gunfight_class", "gunfight_flag"],
    "sharpshooter": ["sharpshooter_class"],
    "gridiron": ["gridiron_ball", "gridiron_goal", "gridiron_goal_friendly", "gridiron_ballweapon"],
    "mugger": ["mugger_tag"],
    "srescue": ["srescue_tag"],
    "arena": ["arena_flag"],
    "reinforce": ["reinforce_flag"],
    "gun": ["gun_game_last"],
    "dz": ["dropzone_crate"],
}

# a role with this value is allowed to be missing for a mode (the mode works without it)
ALLOW_MISSING = {
    "sas": ["sas_crossbow"],
    "gridiron": ["gridiron_ballweapon"],
    "dz": ["dropzone_crate"],
}

# capability roles: not a mode's item, but the answer to "does this era load the HMW script this
# code patches / calls". Every era must answer them ("1" or "none"), in no era may they be absent.
CAP_ROLES = ["hp_hmw_layer", "nuke_script"]

# the ONLY mode an era may hide. The user's rule (25 Dec): era hmw stays exactly as it was, and
# Demolition was hidden there before the one-list rule; every other era shows every mode.
HIDDEN_ALLOWED = {"hmw": {"dd"}}

# the mode scripts: the gametypes of data\mwx plus the helpers the modes call. A new era-name
# comparison in any of them fails rule 4.
MODE_SCRIPT_GLOBS = ["data/mwx/maps/mp/gametypes/*.gsc"]
MODE_SCRIPT_FILES = ["data/mwx/scripts/mp/mwx_hp_aw.gsc",
                     "data/mwx/scripts/mp/mwx_hp_spawn.gsc",
                     "data/mwx/scripts/mp/mwx_sab_aw.gsc"]

ERA_NAMES = ["hmw", "mwr", "mw2"]


def read(path):
    with open(path, "r", encoding="utf-8-sig") as handle:
        return handle.read()


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"(?m)//.*$", "", text)


def main():
    table = json.loads(read(MODES))
    eras = table["eras"]
    problems = []

    one_list = table.get("modes")
    if not isinstance(one_list, list) or not one_list:
        print("modes.json: no \"modes\" list (the one mode list for every era)")
        return 1

    # 0. every fragment must be in the loader's shape: {"eras": {...}} or {"<era>": {...}}.
    #    A fragment whose fields sit at the top (e.g. {"id": "mwr", "guns": ...}) merges into the
    #    ROOT of the joined table and the era stays empty (MWR's and SIDE's were like that).
    folder = os.path.join(ROOT, "data", "mwx", "eras")
    for entry in sorted(os.listdir(folder)):
        if not entry.endswith(".json"):
            continue
        try:
            fragment = json.loads(read(os.path.join(folder, entry)))
        except ValueError as error:
            problems.append("%s is not valid json: %s" % (entry, error))
            continue
        if not isinstance(fragment, dict):
            problems.append("%s: not an object" % entry)
            continue
        known = {"eras"} | set(eras.keys())
        if not (set(fragment.keys()) & known):
            problems.append("%s: none of its top-level keys is \"eras\" or an era name (%s) - the "
                            "loader would merge it into the root and the era would stay empty"
                            % (entry, ", ".join(sorted(eras.keys()))))

    # the roles of the other fragments (survival.json ...): gen-era.py joins them, so the check does too
    for entry in sorted(os.listdir(folder)):
        if not entry.endswith(".json") or entry == "modes.json":
            continue
        fragment = json.loads(read(os.path.join(folder, entry)))
        parts = fragment.get("eras", fragment)
        for era in eras:
            part = parts.get(era)
            if isinstance(part, dict) and isinstance(part.get("roles"), dict):
                for role, value in part["roles"].items():
                    eras[era].setdefault("roles", {}).setdefault(role, value)

    # 1. the modes are the same for every era: only the documented hmw exception may be hidden
    for era, data in eras.items():
        for mode, state in data.get("modes", {}).items():
            allowed = HIDDEN_ALLOWED.get(era, set())
            if state != "hidden":
                problems.append("%s.modes.%s: \"%s\" - an era no longer says how a mode plays, the "
                                "modes are the same for every era (only \"hidden\" is left, and only "
                                "for %s)" % (era, mode, state, HIDDEN_ALLOWED))
            elif mode not in allowed:
                problems.append("%s.modes.%s: hidden - every mode is visible in every era (user rule, "
                                "25 Dec); the only allowed exception is %s" % (era, mode, HIDDEN_ALLOWED))
            elif mode not in one_list:
                problems.append("%s.modes.%s: not in the one mode list" % (era, mode))

    # 2. every mode of the one list must have the roles its code needs in every era
    for era, data in eras.items():
        roles = data.get("roles", {})
        hidden = data.get("modes", {})
        for mode in one_list:
            if hidden.get(mode) == "hidden":
                continue
            for role in MODE_ROLES.get(mode, []):
                if role in roles:
                    continue
                if role in ALLOW_MISSING.get(mode, []):
                    continue
                problems.append("%s: mode %s is in the one list but role %s has no value (the mode "
                                "would not run in that era)" % (era, mode, role))

    # 3. a capability role is answered in every era
    for role in CAP_ROLES:
        for era in eras:
            if role not in eras[era].get("roles", {}):
                problems.append("%s: capability role %s has no value (every era must answer it, "
                                "\"1\" or \"none\")" % (era, role))

    # 4. no era name in a mode script (the era's data answers, never a name)
    scripts = []
    for pattern in MODE_SCRIPT_GLOBS:
        scripts += sorted(glob.glob(os.path.join(ROOT, pattern)))
    for relative in MODE_SCRIPT_FILES:
        path = os.path.join(ROOT, relative)
        if os.path.isfile(path):
            scripts.append(path)
        else:
            problems.append("%s: the mode script list names a file that does not exist" % relative)
    for path in scripts:
        text = strip_comments(read(path))
        for name in ERA_NAMES:
            if '"%s"' % name in text:
                problems.append("%s: names era \"%s\" - a mode script must not branch on an era name "
                                "(ask the era's roles instead)" % (os.path.relpath(path, ROOT), name))

    # 5. every role the code asks for must be answered in era hmw (era hmw = no difference)
    asked = set()
    for pattern in ("data/mwx/maps/mp/gametypes/*.gsc", "data/mwx/scripts/mp/*.gsc",
                    "data/mwx/tests/*.gsc"):
        for path in glob.glob(os.path.join(ROOT, pattern)):
            text = read(path)
            asked.update(re.findall(r'mwx_era::role\("([a-z0-9_]+)"\)', text))
            # the small per-mode wrappers: era("role")
            asked.update(re.findall(r'[a-z]+era\("([a-z0-9_]+)"', text))

    hmw = eras["hmw"].get("roles", {})
    for role in sorted(asked - set(hmw)):
        problems.append("role %s is asked by the code but era hmw does not answer it" % role)

    # 6. every class name an era table uses must be one gen-era.py emits, else the guns never reach
    #    mwx_era::list (MWR's table said "heavy"/"melee" and the generator knew neither)
    gen = os.path.join(ROOT, "tools", "era", "gen-era.py")
    classes = []
    if os.path.isfile(gen):
        match = re.search(r"GUN_CLASSES\s*=\s*\[(.*?)\]", read(gen), re.S)
        if match:
            classes = re.findall(r'"([a-z0-9_]+)"', match.group(1))
    if classes:
        for era, data in eras.items():
            guns = data.get("guns", {})
            if not isinstance(guns, dict):
                continue
            for slot, by_class in guns.items():
                if not isinstance(by_class, dict):
                    continue
                for klass, refs in by_class.items():
                    if isinstance(refs, list) and refs and klass not in classes:
                        problems.append("%s.guns.%s.%s: %d guns in a class gen-era.py does not emit "
                                        "(GUN_CLASSES) - they never reach the GSC list"
                                        % (era, slot, klass, len(refs)))

    # 7. the generated readers must carry what modes.json says
    gsc = read(GSC)
    lua = read(LUA)
    one_list_literal = "[%s]" % ", ".join('"%s"' % mode for mode in one_list)
    # the one list: every era answers the same list("modes")
    if one_list_literal not in gsc:
        problems.append("generated GSC: the one mode list %s is missing (run gen-era.py)"
                        % one_list_literal)
    for era, data in eras.items():
        for mode, state in data.get("modes", {}).items():
            if state != "hidden":
                continue
            if 'case "%s": return "hidden";' % mode not in gsc:
                problems.append("generated GSC: %s.%s hidden is missing (run gen-era.py)" % (era, mode))
            if '%s = "hidden"' % mode not in lua:
                problems.append("generated Lua: %s.%s hidden is missing (run gen-era.py)" % (era, mode))
        for role, value in data.get("roles", {}).items():
            if isinstance(value, str) and 'case "%s": return "%s";' % (role, value) not in gsc:
                problems.append("generated GSC: %s.%s = %s is missing (run gen-era.py)"
                                % (era, role, value))

    if problems:
        print("%d problem(s):" % len(problems))
        for line in problems:
            print("  " + line)
        return 1

    print("modes: one list of %d modes in %d eras, %d roles asked, generated readers agree"
          % (len(one_list), len(eras), len(asked)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
