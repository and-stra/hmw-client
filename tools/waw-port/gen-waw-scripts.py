"""Generate the H1/mwx map script set for a ported WaW map (WAW-PILOT-1 item 2).

The WaW map script cannot run in H1 (its helpers do not exist), so the H1 script is generated
from what the WaW script *says*: the fx and ambient script names, the compass material, the
factions and the dvars. The mwx_mode_tags() helper is copied out of the MW3 port templates
(tools/mw3-port/templates/*.gsc), because every port needs the same fix.

    python tools\\waw-port\\gen-waw-scripts.py work\\waw\\pipeline\\mp_dome\\oat --out work\\waw\\pipeline\\mp_dome\\scripts
    python tools\\waw-port\\gen-waw-scripts.py <oat dump> --out <dir> [--write]
"""
import argparse
import io
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TEMPLATE = os.path.join(REPO, "tools", "mw3-port", "templates", "mp_hillside_ss.gsc")
GAMETYPES = "dm war dom conf sd sab ctf koth hp twar"


def read(path):
    with io.open(path, encoding="utf-8", errors="replace") as f:
        return f.read().replace("\r\n", "\n")


def mode_tags_helper():
    """Every helper the mwx_mode_tags() block needs, from the MW3 template (our own code).

    mwx_mode_tags() calls mwx_hp_spawnpoint() and mwx_koth_zone_bad() (which calls
    mwx_koth_spawn_radio()), so inlining only mwx_mode_tags() leaves the map script uncompilable
    - that is why the first mp_waw_dome script did not compile. All top level functions of the
    template except main() are copied.
    """
    text = read(TEMPLATE)
    functions = []
    for match in re.finditer(r'^([a-zA-Z_][a-zA-Z0-9_]*)\s*\([^)]*\)\s*\n\{', text, re.MULTILINE):
        if match.group(1) == "main":
            continue
        start = match.start()
        depth = 0
        i = text.index("{", start)
        end = i
        while end < len(text):
            if text[end] == "{":
                depth += 1
            elif text[end] == "}":
                depth -= 1
                if depth == 0:
                    end += 1
                    break
            end += 1
        functions.append(text[start:end])
    return "\n\n".join(functions)


def find(pattern, text, default=None):
    m = re.search(pattern, text)
    if not m:
        return default
    return m.group(1) if m.groups() else m.group(0)


def air_helper():
    """data/mwx/scripts/waw_air.gsc without its header: heli circuit + airstrike height."""
    text = read(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "mwx", "scripts", "waw_air.gsc"))
    return text[text.index("mwx_waw_air()"):].strip()


def spawn_height(ents_path):
    """mean z of the info_player_* spawns - the height the fog is looked at from (NIGHT2 4)"""
    text = read(ents_path)
    zs = []
    for block in re.findall(r'\{(.*?)\}', text, re.S):
        if not re.search(r'"classname"\s+"info_player', block):
            continue
        origin = re.search(r'"origin"\s+"([-\d.eE+ ]+)"', block)
        if not origin:
            continue
        parts = origin.group(1).split()
        if len(parts) >= 3:
            try:
                zs.append(float(parts[2]))
            except ValueError:
                pass
    return sum(zs) / len(zs) if zs else 0.0


def fog_and_vision(map_name, oat_dir, waw_name):
    """WaW's fog values and vision, in H1's form (WAW-PILOT-1-20 item 1).

    WaW: createart/<map>_art.gsc sets `scr_fog_*` dvars and calls
    setVolFog(nearplane, exphalfplane, exphalfheight, baseheight, r, g, b, 0).
    H1 (as the MW3 ports ship it): createart/<map>_fog.gsc + _fog_hdr.gsc with
    maps\\_utility::create_vision_set_fog, and an art script that calls setupfog() + visionsetnaked().
    """
    art_path = os.path.join(oat_dir, "maps", "mp", "createart", "%s_art.gsc" % (waw_name or map_name))
    art = read(art_path) if os.path.isfile(art_path) else ""
    dvars = dict(re.findall(r'setdvar\(\s*"(scr_fog_\w+)"\s*,\s*"([^"]*)"\s*\)', art))
    vol = re.search(r'setVolFog\(\s*([-\d.]+)\s*,\s*([-\d.]+)\s*,\s*([-\d.]+)\s*,\s*([-\d.]+)\s*,'
                    r'\s*([-\d.]+)\s*,\s*([-\d.]+)\s*,\s*([-\d.]+)', art)
    # `setVolFog(...)` is called after the dvars, so its numbers are the ones the engine ends with
    # (castle: dvars 601.593 / 3759.28, setVolFog 814.911 / 1763.99 - NIGHT2 4)
    near = dvars.get("scr_fog_nearplane")
    half = dvars.get("scr_fog_exp_halfplane")
    if vol:
        v = vol.groups()
        near = v[0]
        half = v[1]
        rgb = (v[4], v[5], v[6])
    else:
        rgb = (dvars.get("scr_fog_red"), dvars.get("scr_fog_green"), dvars.get("scr_fog_blue"))
    if not near or not half or any(c is None for c in rgb):
        return None
    # NIGHT2 4: WaW's `exphalfplane` is the distance where the fog reaches HALF, and the fog density
    # halves every `exphalfheight` above `baseheight`. H1's vision set has no height term, so the
    # halfway distance absorbs it: halfway = exphalfplane / density(eye height). Without this the
    # ported fog is too thick wherever the map's fog pools low (castle view 3, airfield).
    halfheight = dvars.get("scr_fog_exp_halfheight")
    baseheight = dvars.get("scr_fog_baseheight")
    if vol:
        halfheight = vol.group(3)          # setVolFog wins over the dvars (it runs after them)
        baseheight = vol.group(4)
    density = 1.0
    if halfheight and baseheight:
        try:
            z = spawn_height(os.path.join(oat_dir, "maps", "mp", "%s.d3dbsp.ents" % (waw_name or map_name)))
            density = 0.5 ** ((z - float(baseheight)) / float(halfheight))
        except (TypeError, ValueError):
            density = 1.0
    # Dome's fog lies 1600 units under the map (halving every 215): at eye height next to nothing is
    # left of it. Without the height the 190 units would hide the whole map.
    density = max(density, 0.001)
    if density > 0:
        half = "%.3f" % (float(half) / density)
    vision_path = os.path.join(oat_dir, "vision", "%s.vision" % (waw_name or map_name))
    vision = None
    if os.path.isfile(vision_path):
        # the vision carries the port's name (the map is renamed, so its vision file is too); the
        # WaW name inside it (mp_drum) would be an old-name reference the name check fails on
        vision = map_name
    return {"near": near, "half": half, "rgb": rgb, "vision": vision,
            "vision_shipped": False, "vision_path": vision_path}


def fog_script(map_name, values, hdr):
    # H1 MULTIPLAYER form (F:\cod-gsc-source\H1-GSC\maps\createart\mp_crash_fog.gsc): the fog set
    # comes from maps\mp\_art::create_vision_set_fog. `maps\_utility` is a single player script and
    # no MP zone ships it, so it broke the script link of every map (WAW-PILOT-1-22). setupfog() is
    # empty in the stock files.
    # WAW 4 (23 Dec): back to look3. Removing hdrcolorintensity made the fog brighter, and a live
    # measurement (the main worker's DONE-DAY3-FOG.md) is the one that can set the value, so the
    # 12.0 that look3 used stays until then. The rule goes here afterwards.
    lines = ["// %s_fog%s: WaW's own fog values in H1's multiplayer form (tools\\waw-port\\gen-waw-scripts.py)."
             % (map_name, "_hdr" if hdr else "")]
    lines += ["main()", "{", '\tent = maps\\mp\\_art::create_vision_set_fog( "%s" );' % map_name,
              "\tent.startdist = %s;" % values["near"],
              "\tent.halfwaydist = %s;" % values["half"],
              "\tent.red = %s;" % values["rgb"][0],
              "\tent.green = %s;" % values["rgb"][1],
              "\tent.blue = %s;" % values["rgb"][2],
              "\tent.maxopacity = 1;",
              "\tent.transitiontime = 0;",
              "\tent.sunfogenabled = 0;"]
    if hdr:
        # 12 gives WaW's haze in H1's exposure (live test 23 Dec: 1 and 3 are invisible). WaW's colour is a
        # display colour; above two thirds it turns into a glowing white wall (courtyard: 1 1 1).
        brightest = max(float(c) for c in values["rgb"])
        lines += ["\tent.hdrcolorintensity = %.2f;" % (12.0 * min(1.0, 0.66 / brightest) if brightest > 0 else 12.0), "\tent.sunred = 1;", "\tent.sungreen = 0;",
                  "\tent.sunblue = 0;"]
    lines += ["}", "", "setupfog()", "{", "}", ""]
    return lines


def art_script(map_name, values):
    lines = ["// %s_art: WaW's fog, set the way H1's multiplayer maps do it (mp_crash_art.gsc)." % map_name,
             "main()", "{", "\tlevel.tweakfile = 1;"]
    if values is not None:
        # the stock art script picks the HDR or the LDR fog by isusinghdr()
        lines += ["\tif ( isusinghdr() )", "\t{",
                  "\t\tmaps\\createart\\%s_fog_hdr::main();" % map_name, "\t}", "\telse", "\t{",
                  "\t\tmaps\\createart\\%s_fog::main();" % map_name, "\t}"]
        # The fog set only takes effect once its vision set is active (DONE-DAY3-FOG, 23 Dec: with
        # setupfog() alone level.vision_set_fog stays empty and the map draws WaW's raw gfxmap fog)
        lines.append('\tvisionsetnaked( "%s", 0 );' % map_name)
        # In multiplayer nothing hands the table to the engine: without this call the map has no fog at
        # all (creating the set also ends the gfxmap's own fog).
        lines.append("\tlevel thread applyfog();")
    lines += ["}", ""]
    if values is not None:
        lines += ["applyfog()", "{", "\tfor ( i = 0; i < 3; i++ )", "\t{", "\t\twait 0.5;",
                  '\t\tcommon_scripts\\utility::set_fog_to_ent_values( level.vision_set_fog["%s"], 0 );' % map_name,
                  "\t}", "}", ""]
    return lines


def generate(map_name, waw_script, oat_dir, bots=False, waw_name=None):
    fx = find(r'maps\\mp\\%s_fx::main\(\)' % map_name, waw_script)
    art = find(r'maps\\mp\\createart\\%s_art::main\(\)' % map_name, waw_script)
    amb = find(r'maps\\mp\\%s_amb::main\(\)' % map_name, waw_script)
    waw_fx_path = os.path.join(oat_dir, "maps", "mp", "%s_fx.gsc" % (waw_name or map_name))
    waw_fx_script = read(waw_fx_path) if os.path.isfile(waw_fx_path) else None
    # the createfx placements: WaW's createfx file rewritten to H1's form (maps\createfx\<map>_fx.gsc
    # with createOneshotEffect/createLoopEffect from common_scripts\_createfx, as the MW3 ports do)
    createfx_lines = None
    # WaW's fog + vision in H1's form (createart/<map>_fog.gsc / _fog_hdr.gsc + the art script)
    fog = fog_and_vision(map_name, oat_dir, waw_name)
    waw_createfx = os.path.join(oat_dir, "maps", "mp", "createfx", "%s_fx.gsc" % (waw_name or map_name))
    if os.path.isfile(waw_createfx):
        createfx_body = read(waw_createfx)
        for helper in ("createOneshotEffect", "createLoopEffect"):
            createfx_body = createfx_body.replace("maps\\mp\\_utility::" + helper + "(", helper + "(")
        createfx_lines = ["// %s_fx: WaW createfx placements for H1 (tools\\waw-port\\gen-waw-scripts.py)." % map_name,
                          "#include common_scripts\\utility;",
                          "#include common_scripts\\_createfx;"]
        createfx_lines += createfx_body.splitlines()
        createfx_lines.append("")
    compass = find(r'setupMiniMap\(\s*"([^"]+)"', waw_script, "compass_map_mp_%s" % map_name)
    # the compass image/material is map-owned: it follows the port name (mp_dome -> mp_waw_dome)
    if waw_name and waw_name != map_name and compass:
        compass = compass.replace(waw_name, map_name)
    allies = find(r'game\["allies"\]\s*=\s*"([^"]+)"', waw_script, "allies")
    axis = find(r'game\["axis"\]\s*=\s*"([^"]+)"', waw_script, "axis")
    attackers = find(r'game\["attackers"\]\s*=\s*"([^"]+)"', waw_script, "allies")
    defenders = find(r'game\["defenders"\]\s*=\s*"([^"]+)"', waw_script, "axis")
    compass_range = find(r'setdvar\(\s*"compassmaxrange"\s*,\s*"([^"]+)"', waw_script)
    specular = find(r'setdvar\(\s*"r_specularcolorscale"\s*,\s*"([^"]+)"', waw_script)

    lines = []
    lines.append("// %s: generated by tools\\waw-port\\gen-waw-scripts.py from the WaW map script." % map_name)
    lines.append("// WaW calls its own fx/art/ambient scripts; they are stubbed here (see the stubs).")
    lines.append("main()")
    lines.append("{")
    lines.append("\tmaps\\mp\\%s_fx::main();" % map_name)
    if fog is not None:
        # WaW's main script calls its art script (fog + vision); H1 reads it from maps\createart
        lines.append("\tmaps\\createart\\%s_art::main();" % map_name)
    lines.append("\tmaps\\mp\\%s_amb::main();" % map_name)
    if createfx_lines:
        lines.append("\tmaps\\createfx\\%s_fx::main();" % map_name)
    if bots:
        lines.append("\tmaps\\mp\\%s_bots::mwx_bw_setup();" % map_name)
    lines.append("\tmwx_waw_air();")
    lines.append("\tmwx_mode_tags();")
    lines.append("\tmaps\\mp\\_load::main();")
    if bots:
        lines.append("\tmaps\\mp\\%s_bots::mwx_bw_override_wander();" % map_name)
    lines.append('\tmaps\\mp\\_compass::setupminimap( "%s" );' % compass)
    # docs/subsystems/factions.md: a map script must not set game["allies"]/game["axis"]; the
    # arena's allieschar/axischar decide the factions (removed 10 Dec for the AW ports)
    lines.append('\tgame["attackers"] = "%s";' % attackers)
    lines.append('\tgame["defenders"] = "%s";' % defenders)
    if compass_range:
        lines.append('\tsetdvar( "compassmaxrange", "%s" );' % compass_range)
    if specular:
        lines.append('\tsetdvar( "r_specularcolorscale", "%s" );' % specular)
    lines.append("}")
    lines.append("")
    lines.append(air_helper())
    lines.append("")
    lines.append(mode_tags_helper())
    lines.append("")

    # The WaW fx script precaches its effects with loadfx() and then places them from the createfx
    # script (createOneshotEffect + a spawnfx helper). loadfx() exists in H1 and the effects are in
    # the dump under the same names, so the precache is generated; the placement is not, because
    # the spawnfx helpers live in an H1 zone that is not loaded (the same reason the AW port
    # commented its createfx call out - an unresolved reference fails the whole script link).
    fx_precache = []
    # line by line, so a commented-out precache (WaW's own script comments several out, e.g.
    # weapon/muzzleflashes/heavy and weapon/flak/fx_flak_cloudflash_night) is not loaded by us either
    for line in (waw_fx_script or "").splitlines():
        match = re.search(r'level\._effect\[\s*"([^"]+)"\s*\]\s*=\s*loadfx\(\s*"([^"]+)"\s*\)',
                          line.split('//')[0])
        if match:
            fx_precache.append((match.group(1), match.group(2)))

    # WaW's scripts also name effects its own zone does not have (leftovers), and an effect made only of
    # elements H1 cannot play is not converted. loadfx() of those logs a missing asset on every load:
    # they are left out here, and so are their placements.
    effects = os.path.join(oat_dir, "..", "dump", map_name, "effects")
    if os.path.isdir(effects):
        shipped = {os.path.relpath(os.path.join(root, name), effects).replace("\\", "/").rsplit(".", 1)[0].lower()
                   for root, _dirs, names in os.walk(effects) for name in names}
        missing = {alias: effect for alias, effect in fx_precache if effect.lower() not in shipped}
        fx_precache = [(alias, effect) for alias, effect in fx_precache if alias not in missing]
        if missing:
            print("  %s: %d effect(s) not in the zone, left out: %s" % (map_name, len(missing), sorted(set(missing.values()))))
        if missing and createfx_lines:
            kept, skipping = [], False
            for line in createfx_lines:
                start = re.search(r'create(?:Oneshot|Loop)Effect\(\s*"([^"]+)"', line, re.I)
                if start:
                    skipping = start.group(1) in missing
                elif skipping and not re.match(r'\s*ent\.', line):
                    skipping = False
                if not skipping:
                    kept.append(line)
            createfx_lines = kept
    fx_lines = ["// %s_fx: precache of the WaW effects (generated by tools\\waw-port\\gen-waw-scripts.py)." % map_name,
                "// The WaW createfx placement needs H1's spawnfx helpers, which no loaded zone ships,",
                "// so the effects are preloaded but not placed (see the report).",
                "main()", "{", "\tprecacheFX();", "}", "",
                "precacheFX()", "{"]
    for alias, effect in fx_precache:
        fx_lines.append('\tlevel._effect["%s"] = loadfx("%s");' % (alias, effect))
    fx_lines += ["}", ""]
    fx_stub = fx_lines
    # NIGHT 6 (map sound): WaW's ambient packages (`script_ambientpackage` on the ambient_package
    # triggers) are T4 assets we do not convert, but the *alias lists* behind them are (the dump's
    # sounds/). Play the map's own ambient aliases as one loop; H1 has `ambientplay(alias, fade)`.
    amb_aliases = ambient_aliases(oat_dir, map_name)
    if amb_aliases:
        amb_stub = ["// %s_amb: WaW's own ambient alias lists, played as H1 ambient loops." % map_name,
                    "// The ambient *packages* (script_ambientpackage on the ambient_package triggers)",
                    "// are T4 assets we do not convert; these are the alias lists the zone carries.",
                    "main()", "{"]
        for alias in amb_aliases:
            amb_stub.append('\tambientplay("%s", 1);' % alias)
        amb_stub += ["}", ""]
    else:
        amb_stub = ["// %s_amb: no WaW ambient alias list in the zone." % map_name,
                    "main()", "{", "}", ""]

    return {
        os.path.join("mp", "%s.gsc" % map_name): "\n".join(lines),
        os.path.join("mp", "%s_fx.gsc" % map_name): "\n".join(fx_stub),
        os.path.join("createfx", "%s_fx.gsc" % map_name): "\n".join(
            createfx_lines if createfx_lines else ["// %s_fx: no WaW createfx script" % map_name, "main()", "{", "}", ""]),
        os.path.join("mp", "%s_amb.gsc" % map_name): "\n".join(amb_stub),
        os.path.join("createart", "%s_art.gsc" % map_name): "\n".join(art_script(map_name, fog)),
        os.path.join("createart", "%s_fog.gsc" % map_name): "\n".join(fog_script(map_name, fog, False))
        if fog else "",
        os.path.join("createart", "%s_fog_hdr.gsc" % map_name): "\n".join(fog_script(map_name, fog, True))
        if fog else "",
        "%s.arena" % map_name: "\n".join([
            "// %s (WaW port) - the mwx arena block (hmw-usermaps/<map>/<map>.arena)." % map_name,
            "{",
            '    map         "%s"' % map_name,
            # longname stays the WaW name: mp_waw_dome -> "Dome", not "Waw Dome"
            '    longname    "%s"' % map_name.replace("mp_", "").replace("waw_", "").replace("_", " ").title(),
            '    gametype    "%s"' % GAMETYPES,
            '    description "World at War (ported)"',
            '    mapimage    "compass_map_%s"' % map_name,
            '    mapoverlay  "compass_overlay_map_%s"' % map_name.replace("mp_", ""),
            '    mappack     "0"',
            "}",
            "",
        ]),
    }


def ambient_aliases(oat_dir, map_name):
    """The ambient alias lists the built zone carries (the dump's sounds/*.json).

    NIGHT 6: WaW's ambient *packages* are T4 assets we do not convert; the alias lists behind them
    are converted (the dump's sounds/), so the amb script plays those directly.
    """
    dump = os.path.join(os.path.dirname(os.path.abspath(oat_dir)), "dump", map_name, "sounds")
    if not os.path.isdir(dump):
        return []
    names = [os.path.splitext(f)[0] for f in os.listdir(dump) if f.endswith(".json")]
    preferred = ("amb_wind", "amb_forest", "amb_creek", "amb_birds", "amb_insects", "amb_rain",
                 "amb_distant", "amb_water")
    chosen = []
    for prefix in preferred:
        for name in sorted(names):
            if name.startswith(prefix) and name not in chosen:
                chosen.append(name)
                break
        if len(chosen) >= 1:
            break
    if not chosen:
        # no preferred name: any amb_* alias (asylum has amb_wind_l, bgate amb_crowd_*, ...)
        chosen = [n for n in sorted(names) if n.startswith('amb_')][:1]
    return chosen[:1]          # H1 keeps one ambient loop per call


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("oat", help="OAT dump folder of the map (has maps/mp/<map>.gsc)")
    ap.add_argument("--out", required=True)
    ap.add_argument("--map", dest="map_name", help="WaW map whose script is read (e.g. mp_dome)")
    ap.add_argument("--name", dest="port_name",
                    help="name of the port (e.g. mp_waw_dome); defaults to --map")
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--bots-dir", help="folder with <map>_bots.gsc from waw-waypoints.py; adds the "
                                      "bot setup/override calls and copies the module into mp\\")
    args = ap.parse_args()

    mp_dir = os.path.join(args.oat, "maps", "mp")
    scripts = sorted(f for f in os.listdir(mp_dir)
                     if f.endswith(".gsc") and not f.endswith(("_fx.gsc", "_amb.gsc"))) if os.path.isdir(mp_dir) else []
    if args.map_name:
        scripts = [s for s in scripts if s == args.map_name + ".gsc"]
    if not scripts:
        print("no map scripts in %s" % mp_dir)
        return 1

    for script in scripts:
        waw_name = os.path.splitext(script)[0]
        map_name = args.port_name or waw_name
        waw = read(os.path.join(mp_dir, script))
        bots_path = None
        if args.bots_dir:
            candidate = os.path.join(args.bots_dir, "%s_bots.gsc" % map_name)
            if os.path.isfile(candidate):
                bots_path = candidate
            else:
                print("warning: no %s (bots stay engine-node only)" % candidate)
        files = generate(map_name, waw, args.oat, bots=bots_path is not None, waw_name=waw_name)
        if bots_path:
            files[os.path.join("mp", "%s_bots.gsc" % map_name)] = read(bots_path)
        for rel, text in files.items():
            path = os.path.join(args.out, rel)
            if args.write:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                io.open(path, "w", encoding="utf-8", newline="\r\n").write(text)
                print("wrote %s" % path)
            else:
                print("would write %s (%d bytes)" % (path, len(text)))
    return 0


if __name__ == "__main__":
    sys.exit(main())

