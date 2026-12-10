"""Stage the 5 stand-ins for the missing-asset names no zone of this install ships.

PT-FIX round 2 (10 Dec): after the stock menu art, the prop models, the melee sounds and the four
sniper reticles were added, the missing-asset log still had five names that exist in **no** zone of
the install (the referencing content is HMW's, which we do not edit):

    xmodel,vehicle_apache
    fx,fire/fire_smoke_trail_l
    fx,fx/explosions/sentry_gun_explosion
    fx,fx/smoke/sentry_turret_overheat_smoke
    sound,melee_generic_hit

Two of them are the real asset under the name the engine asks for (`fx/fire/fire_smoke_trail_l`
exists with the `fx/` prefix; the melee alias is `melee_generic_hit_default`). The other three reuse
the closest shipped asset: the sentry explosion is HMW's tanker explosion, the overheat smoke is the
black helicopter smoke trail, and `vehicle_apache` is HMW's pavelow model (same silhouette class;
the game only shows it from the ground). Adding only - nothing is replaced or removed.

The files go to `<zones.dump>\\baseline_assets\\` and the `baseline_assets` part of
`tools\\zone\\repack.ps1` builds them into mwx_killstreaks.

    python tools\\zone\\stage-baseline-assets.py
"""
import io
import os
import shutil

DUMP = r"F:\hmw-workspace\work\dump"
OUT = os.path.join(DUMP, "baseline_assets")

# (source relative path, destination relative path)
COPIES = [
    ("hmw_killstreak/effects/fx/fire/fire_smoke_trail_l.fxe", "effects/fire/fire_smoke_trail_l.fxe"),
    ("hmw_killstreak/effects/fx/explosions/tanker_explosion.fxe", "effects/fx/explosions/sentry_gun_explosion.fxe"),
    ("hmw_killstreak/effects/fx/smoke/smoke_trail_black_heli.fxe", "effects/fx/smoke/sentry_turret_overheat_smoke.fxe"),
    ("hmw_killstreak/xmodel/vehicle_pavelow.xmb", "xmodel/vehicle_apache.xmb"),
    ("stock_gameplay/sounds/melee_generic_hit_default.json", "sounds/melee_generic_hit.json"),
]

MANIFEST = [
    "// part \"baseline_assets\" - stand-ins for the 5 missing-asset names no zone of this install ships",
    "// staged by tools\\zone\\stage-baseline-assets.py (copies of the closest shipped asset)",
]


def main():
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

    # the melee alias is the real one under a new name
    alias = os.path.join(OUT, "sounds", "melee_generic_hit.json")
    if os.path.isfile(alias):
        text = io.open(alias, encoding="utf-8", newline="").read()
        text = text.replace("melee_generic_hit_default", "melee_generic_hit")
        io.open(alias, "w", encoding="utf-8", newline="").write(text)

    os.makedirs(OUT, exist_ok=True)
    io.open(os.path.join(OUT, "baseline_assets.csv"), "w", encoding="utf-8", newline="").write(
        "\r\n".join(MANIFEST) + "\r\n")
    print("staged %d file(s) into %s" % (staged, OUT))


if __name__ == "__main__":
    main()
