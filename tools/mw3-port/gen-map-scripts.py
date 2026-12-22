"""Write the MW3 port map scripts with mwx_mode_tags() inlined (PARALLEL-1 P2, L19).

HMW's hp.gsc builds its hp zones (and its _gameobjects::main() allow list) only for the map
names its is_not_h1_map()/ish1map() switches know; our ports are in neither list, so hp crashed
on `level.globalvariable[0] = "hq"` and, after the seed, _gameobjects::main() still deleted the
hq radios. `data\\mwx\\scripts\\mode_tags.gsc` now sets the non-H1 value and builds the hp zone
list; every port's map script has to call it before `maps\\mp\\_load::main()`.

The helper is INLINED into the map script (the same reason the AW ports do it): the script is
also built into the map's zone, and a zone rawfile cannot resolve a script that only exists on
the mod path. `tools\\mw3-port\\port-map.ps1` copies `templates\\<map>.gsc` into the build tree,
so the template carries the same text.

    python tools\\mw3-port\\gen-map-scripts.py            # dry run (lists what changes)
    python tools\\mw3-port\\gen-map-scripts.py --write
"""
import argparse
import io
import os

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TEMPLATES = os.path.join(REPO, "tools", "mw3-port", "templates")
LOOSE = os.path.join(REPO, "data", "mwx", "maps", "mp")
MODE_TAGS = os.path.join(REPO, "data", "mwx", "scripts", "mode_tags.gsc")

# The MW3 maps port-map.ps1 has a template for and that are shipped as usermaps
# (docs\\backlog.md's MW3 table). mp_boardwalk/... are templates for maps not ported yet.
MAPS = [
    "mp_hillside_ss", "mp_aground_ss", "mp_burn_ss", "mp_six_ss", "mp_crosswalk_ss",
    "mp_moab", "mp_nola", "mp_qadeem", "mp_roughneck", "mp_cement",
    "mp_italy", "mp_meteora", "mp_morningwood", "mp_overwatch", "mp_shipbreaker",
    # MW3-AFTERNOON: the four base maps (english\mp_*.ff, no DLC)
    "mp_carbon", "mp_exchange", "mp_interchange", "mp_radar", "mp_boardwalk",
    # CLEAN-STATE M7 (15 Dec): Liberation, Lookout
    "mp_park", "mp_restrepo_ss",
    # CF3-CRASH (17 Dec): Village had no template so its zone script never called mwx_mode_tags()
    # (hp crashed at 0x14050D195, L19 class)
    "mp_village",
    # Q23-2 (22 Dec): Plutonium MW3 Nuketown (mp_nuked); its own script chain (precache ->
    # nuked/_destructible_types) does not exist in H1, the template replaces it.
    "mp_nuked",
    # SIDE-PLUT-PORT-1 (22 Dec): the 7 gap-free Plutonium MW3 maps (tasks\NUKED-CHECK.md ranking)
    "mp_cha_quad", "mp_wasteland_sh", "mp_firingrange", "mp_raid",
    "mp_melee_resort", "mp_boomtown", "mp_tunisia",
]
CALL = "mwx_mode_tags();"
LOAD = "maps\\mp\\_load::main();"


def mode_tags_function():
    """The `mwx_mode_tags()` function (and its comment block) from the shared script."""
    text = io.open(MODE_TAGS, encoding="utf-8").read().replace("\r\n", "\n")
    index = text.find("\nmwx_mode_tags()")
    if index < 0:
        raise SystemExit("no mwx_mode_tags() in " + MODE_TAGS)
    # keep the comment block that documents the function (the paragraph above the signature)
    head = text[:index].rstrip("\n").split("\n")
    start = len(head)
    # the comment block that documents the function ends at a bare `//` separator
    while start > 0 and head[start - 1].startswith("//") and head[start - 1].strip() != "//":
        start -= 1
    return "\n".join(head[start:] + text[index:].lstrip("\n").split("\n"))


def add_helper(text, helper):
    """Insert the call before _load::main() and append the inlined function once."""
    if "mwx_mode_tags();" not in text:
        if LOAD not in text:
            raise SystemExit("no `%s` line to insert the call before" % LOAD)
        text = text.replace(LOAD, CALL + "\n\t" + LOAD, 1)
    if "mwx_mode_tags()\n{" not in text:
        text = text.rstrip("\n") + "\n\n" + helper
    else:
        # the function is already inlined: refresh it, otherwise an edit to the shared script
        # (L21: the hp block) never reaches the map scripts that are built into the zones
        text = replace_helper(text, helper)
    return text


def replace_helper(text, helper):
    """Swap an inlined mwx_mode_tags() block for the current shared text.

    The block runs from its comment block to the end of the file (the map scripts end with it),
    so the replacement is the helper as-is; anything after it is dropped with the old copy.
    """
    first = helper.split("\n", 1)[0]
    start = text.find(first)
    if start < 0:
        start = text.find("mwx_mode_tags()\n{")
        if start < 0:
            return text
    return text[:start] + helper.rstrip("\n") + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    helper = mode_tags_function()

    for name in MAPS:
        template = os.path.join(TEMPLATES, name + ".gsc")
        loose = os.path.join(LOOSE, name + ".gsc")
        if not os.path.isfile(template):
            print("skip %s: no template" % name)
            continue
        # a shipped loose script wins over the template (it may differ on purpose: hillside's
        # loose copy has no bots calls), so grow whichever file exists for the game copy
        source = loose if os.path.isfile(loose) else template
        current = io.open(source, encoding="utf-8").read().replace("\r\n", "\n")
        updated = add_helper(current, helper)
        if updated == current:
            print("%s: already has the call" % os.path.basename(source))
        elif args.write:
            io.open(source, "w", encoding="utf-8", newline="\r\n").write(updated)
            print("wrote %s" % os.path.relpath(source, REPO))
        else:
            print("would update %s" % os.path.relpath(source, REPO))
        if source != template:
            tpl = io.open(template, encoding="utf-8").read().replace("\r\n", "\n")
            tpl_updated = add_helper(tpl, helper)
            if tpl_updated != tpl:
                if args.write:
                    io.open(template, "w", encoding="utf-8", newline="\r\n").write(tpl_updated)
                    print("wrote %s" % os.path.relpath(template, REPO))
                else:
                    print("would update %s" % os.path.relpath(template, REPO))
        if source == template and not os.path.isfile(loose):
            if args.write:
                io.open(loose, "w", encoding="utf-8", newline="\r\n").write(updated)
                print("wrote %s" % os.path.relpath(loose, REPO))
            else:
                print("would create %s" % os.path.relpath(loose, REPO))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
