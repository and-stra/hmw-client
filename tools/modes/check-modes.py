"""Check the era roles the mode code asks for against data/mwx/eras/modes.json.

    F:\\hmw-workspace\\tools\\python\\python.exe tools\\modes\\check-modes.py

Fails when a mode asks mwx_era::role("x") / mwx_era::list("...") that era hmw does not answer (era
hmw = no difference would break), when an era marked visible in the modes table has no value for a
role its mode needs, or when the generated readers disagree with modes.json.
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

# which mode needs which roles (a mode whose state is not "hidden" must have all of them)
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

# a role with this value is allowed to be missing for a visible mode (the mode works without it)
ALLOW_MISSING = {
    "sas": ["sas_crossbow"],
    "gridiron": ["gridiron_ballweapon"],
    "dz": ["dropzone_crate"],
}


def read(path):
    with open(path, "r", encoding="utf-8-sig") as handle:
        return handle.read()


def main():
    table = json.loads(read(MODES))
    eras = table["eras"]
    problems = []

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

    # 1. every role the code asks for must be answered in era hmw (era hmw = no difference)
    asked = set()
    for pattern in ("data/mwx/maps/mp/gametypes/*.gsc", "data/mwx/scripts/mp/*.gsc",
                    "data/mwx/tests/*.gsc"):
        for path in glob.glob(os.path.join(ROOT, pattern)):
            text = read(path)
            asked.update(re.findall(r'mwx_era::role\("([a-z0-9_]+)"\)', text))
            # the small per-mode wrappers: era("role")
            asked.update(re.findall(r'[a-z]+era\("([a-z0-9_]+)"', text))

    hmw = eras["hmw"]["roles"]
    for role in sorted(asked - set(hmw)):
        problems.append("role %s is asked by the code but era hmw does not answer it" % role)

    # 2. a visible mode must have the roles its code needs (or a value the mode tolerates)
    for era, data in eras.items():
        modes = data.get("modes", {})
        roles = data.get("roles", {})
        for mode, needed in MODE_ROLES.items():
            state = modes.get(mode, "original")
            if state == "hidden":
                continue
            for role in needed:
                if role in roles:
                    continue
                if role in ALLOW_MISSING.get(mode, []):
                    continue
                if era == "hmw" and role in hmw:
                    continue
                problems.append("%s: mode %s is %s but role %s has no value" % (era, mode, state, role))

    # 3. every class name an era table uses must be one gen-era.py emits, else the guns never reach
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

    # 4. the generated readers must carry what modes.json says
    gsc = read(GSC)
    lua = read(LUA)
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

    print("modes: %d roles asked, %d eras, generated readers agree" % (len(asked), len(eras)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
