"""Stage the stand-ins for the missing-asset names no zone of this install ships.

PT-FIX round 2 (10 Dec): after the stock menu art, the prop models, the melee sounds and the four
sniper reticles were added, the missing-asset log still had names that exist in **no** zone of the
install (the referencing content is HMW's or the engine's, which we do not edit):

    xmodel,vehicle_apache
    fx,fire/fire_smoke_trail_l
    fx,fx/explosions/sentry_gun_explosion
    fx,fx/smoke/sentry_turret_overheat_smoke
    sound,melee_generic_hit
    fx,vfx/lights/global/light_motion_tracker      (the MW3 heartbeat's light)
    fx,vfx/water/screen_fx_plunge                  (engine water code; only the AW maps ship them)
    fx,vfx/water/screen_fx_emerge
    fx,vfx/water/player_bubbles_breath
    sound,physics_metal_default                    (only the AW maps ship it)

Two are the real asset under the name the engine asks for (`fx/fire/fire_smoke_trail_l` exists
with the `fx/` prefix; the melee alias is `melee_generic_hit_default`). The rest reuse the closest
shipped asset: the sentry explosion is HMW's tanker explosion, the overheat smoke is the black
helicopter smoke trail, `vehicle_apache` is HMW's pavelow model, the motion-tracker light is the
white square glow, and the water fx / metal sound are the AW map zone's own assets. Adding only -
nothing is replaced or removed.

The files go to `<zones.dump>\\baseline_assets\\` and the `baseline_assets` part of
`tools\\zone\\repack.ps1` builds them into mwx_gameplay.

    python tools\\zone\\stage-baseline-assets.py
"""
import io
import json
import os
import shutil
import subprocess

GAME = r"F:\games\Call of Duty Modern Warfare Remastered"
DUMP = r"F:\hmw-workspace\work\dump"
OUT = os.path.join(DUMP, "baseline_assets")
TMP = os.path.join(DUMP, "baseline-dump")
TOOL = os.path.join(GAME, "x64zt.exe")
USERMAPS = os.path.join(GAME, "hmw-usermaps")

# (source relative path, destination relative path) - copies of assets already in a dump
COPIES = [
    ("hmw_killstreak/effects/fx/fire/fire_smoke_trail_l.fxe", "effects/fire/fire_smoke_trail_l.fxe"),
    ("hmw_killstreak/effects/fx/explosions/tanker_explosion.fxe", "effects/fx/explosions/sentry_gun_explosion.fxe"),
    ("hmw_killstreak/effects/fx/smoke/smoke_trail_black_heli.fxe", "effects/fx/smoke/sentry_turret_overheat_smoke.fxe"),
    ("hmw_killstreak/xmodel/vehicle_pavelow.xmb", "xmodel/vehicle_apache.xmb"),
    ("stock_gameplay/sounds/melee_generic_hit_default.json", "sounds/melee_generic_hit.json"),
]

# (zone file, asset type, asset name, destination name or None) - dumpasset walks the closure
# (fx -> materials/images/techsets, sound -> loaded_sound), so one row stages everything.
DUMPS = [
    (os.path.join(USERMAPS, "mp_laser2", "mp_laser2.ff"), "fx",
     "vfx/lights/global/light_glow_white_square", "vfx/lights/global/light_motion_tracker"),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "fx", "vfx/water/screen_fx_plunge", None),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "fx", "vfx/water/screen_fx_emerge", None),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "fx", "vfx/water/player_bubbles_breath", None),
    # the AW map zones ship `physics_metal_default` / `emt_*` as null aliases (no sound file), so
    # the builder drops them; use the stock/common or another map's real alias under the name.
    (os.path.join(GAME, "zone", "common_mp.ff"), "sound", "physics_metal_clunky_med_default",
     "physics_metal_default"),
    (os.path.join(USERMAPS, "mp_sector17", "mp_sector17.ff"), "sound", "emt_leaf_rustle",
     "emt_tree_leaf_rustle"),
    (os.path.join(USERMAPS, "mp_bigben2", "mp_bigben2.ff"), "sound", "emt_vent_rattle_metal_lp",
     "emt_ac_metal_rattle"),
    # dumpasset does not walk an fx's materials for a map zone, so stage them by hand
    (os.path.join(USERMAPS, "mp_laser2", "mp_laser2.ff"), "material",
     "fx_spotlight_lensflare_rainbow_z5_e10_fog0", None),
    (os.path.join(USERMAPS, "mp_laser2", "mp_laser2.ff"), "material",
     "fx_flare_particle_base_add_atlas_z0_fog0", None),
    (os.path.join(USERMAPS, "mp_laser2", "mp_laser2.ff"), "material",
     "fx_flare_manhole01_glw_add_fog0_nodepth", None),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "material",
     "fx_water_splat_blurry_add_atlas_flit", None),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "material", "cloud_water_bubble", None),
    (os.path.join(USERMAPS, "mp_terrace", "mp_terrace.ff"), "material",
     "fx_waterline_plunge_01_iw_blend_atlas", None),
]

# folder -> asset type (the build source layout); the manifest row is "<type>,<name without ext>"
TYPES = {
    "sounds": "sound", "loaded_sound": "loaded_sound", "effects": "fx", "materials": "material",
    "images": "image", "techsets": "techset", "streamed_images": "image", "xmodel": "xmodel",
}


def dump_asset(zone, typ, name):
    shutil.rmtree(TMP, ignore_errors=True)
    os.makedirs(TMP, exist_ok=True)
    p = subprocess.run([TOOL, "-game", "h1", "dumpasset", typ, name, zone],
                       cwd=TMP, capture_output=True, text=True)
    if "dumped to" not in (p.stdout + p.stderr):
        print("  failed", typ, name)
        return None
    return os.path.join(TMP, "dump", "assets")


def stage_sound_audio(zone, assets, name):
    """A sound alias does not pull its audio: read `soundfile.name` from the alias and dump each
    loaded_sound from the same zone."""
    staged = 0
    alias = os.path.join(assets, "sounds", name + ".json")
    if not os.path.isfile(alias):
        return 0
    try:
        data = json.load(io.open(alias, encoding="utf-8-sig"))
    except ValueError:
        return 0
    names = set()
    for head in data.get("head", []):
        nm = (head.get("soundfile") or {}).get("name")
        if nm and nm != "null":
            names.add(nm)
    for nm in sorted(names):
        dumped = dump_asset(zone, "loaded_sound", nm)
        if not dumped:
            continue
        for dirpath, _, files in os.walk(os.path.join(dumped, "loaded_sound")):
            for fn in files:
                rel = os.path.relpath(os.path.join(dirpath, fn), dumped).replace(os.sep, "/")
                dst = os.path.join(OUT, rel.replace("/", os.sep))
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copyfile(os.path.join(dirpath, fn), dst)
                staged += 1
    return staged


def main():
    os.makedirs(OUT, exist_ok=True)
    staged = 0
    for src_rel, dst_rel in COPIES:
        src = os.path.join(DUMP, src_rel.replace("/", os.sep))
        dst = os.path.join(OUT, dst_rel.replace("/", os.sep))
        if not os.path.isfile(src):
            print("skip (missing source):", src_rel)
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
        staged += 1

    for zone, typ, name, rename in DUMPS:
        if not os.path.isfile(zone):
            print("skip (missing zone):", zone)
            continue
        assets = dump_asset(zone, typ, name)
        if not assets:
            continue
        for dirpath, _, files in os.walk(assets):
            for fn in files:
                src = os.path.join(dirpath, fn)
                rel = os.path.relpath(src, assets).replace(os.sep, "/")
                if rename and typ == "fx" and rel == "effects/" + name + ".fxe":
                    rel = "effects/" + rename + ".fxe"
                elif rename and typ == "sound" and rel == "sounds/" + name + ".json":
                    rel = "sounds/" + rename + ".json"
                dst = os.path.join(OUT, rel.replace("/", os.sep))
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copyfile(src, dst)
                if rename and typ == "sound" and rel == "sounds/" + rename + ".json":
                    text = io.open(dst, encoding="utf-8", newline="").read()
                    # only the alias name, not the soundfile paths (streamed/<name>_0 stays)
                    text = text.replace('"aliasName": "%s"' % name, '"aliasName": "%s"' % rename)
                    io.open(dst, "w", encoding="utf-8", newline="").write(text)
                staged += 1
        if typ == "sound":
            staged += stage_sound_audio(zone, assets, name)

    # the melee alias is the real one under a new name
    alias = os.path.join(OUT, "sounds", "melee_generic_hit.json")
    if os.path.isfile(alias):
        text = io.open(alias, encoding="utf-8", newline="").read()
        text = text.replace("melee_generic_hit_default", "melee_generic_hit")
        io.open(alias, "w", encoding="utf-8", newline="").write(text)

    # manifest: one row per asset file (pixels/statebits/audio are data, loaded_sound is an asset)
    manifest = set()
    for folder, typ in TYPES.items():
        base = os.path.join(OUT, folder)
        if not os.path.isdir(base):
            continue
        for dirpath, _, files in os.walk(base):
            for fn in files:
                ext = os.path.splitext(fn)[1].lower()
                if ext in (".json", ".fxe", ".xmb", ".xsb", ".techset", ".h1Image") or folder == "loaded_sound":
                    rel = os.path.relpath(os.path.join(dirpath, fn), base)
                    manifest.add("%s,%s" % (typ, os.path.splitext(rel.replace(os.sep, "/"))[0]))

    lines = ["// part \"baseline_assets\" - stand-ins for the missing-asset names no zone ships",
             "// staged by tools\\zone\\stage-baseline-assets.py"]
    lines += sorted(manifest)
    io.open(os.path.join(OUT, "baseline_assets.csv"), "w", encoding="utf-8", newline="").write(
        "\r\n".join(lines) + "\r\n")
    print("staged %d file(s), %d manifest row(s) into %s" % (staged, len(manifest), OUT))


if __name__ == "__main__":
    main()
