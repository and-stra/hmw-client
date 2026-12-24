#!/usr/bin/env python3
"""Offline simulation of SIDE's era loadout enforcement (data\\mwx\\scripts\\mp\\mwx_era_loadout.gsc)
over all modes x 3 classes, as v14 item 3 asks.

The rules are transcribed from the script (allowed_refs / ref_of / default_for / enforce), with the
generated era reader's list keys, and driven with the weapon sets a mode gives a player:

  * the class' own loadout (3 classes: an era-native one, one of the other era, one with melee),
  * the special weapons: bomb, flag, UAV laptop, remote control, care package, throwing knife,
  * the fixed-loadout modes' guns: gun game ladder, oic, aon, sas, infect, sharpshooter, hunted,
    gunfight, survival,
  * akimbo and an underbarrel on an allowed gun, the Overkill second primary.

Output: per (mode, class) the weapons the script would take away, with the verdict NORMAL (a foreign
class gun, intended) or BUG (a mode/special weapon the mode needs).

    python tools\\era\\test-era-loadout.py         exit 0 = only NORMAL findings
"""

import sys

# the era reader's list keys (gen-era.py): note there is NO guns_secondary_melee
GUN_LISTS = ["guns_primary_assault", "guns_primary_smg", "guns_primary_lmg", "guns_primary_sniper",
             "guns_primary_shotgun", "guns_secondary_pistol", "guns_secondary_launcher",
             "guns_secondary_shotgun"]
EXTRA_LISTS = ["lethal", "tactical", "deathstreaks"]

MWR = {
    "guns_primary_assault": ["h1_ak47", "h1_m4", "h1_m16"],
    "guns_primary_smg": ["h1_mp5", "h1_uzi"],
    "guns_primary_lmg": ["h1_rpd", "h1_saw"],
    "guns_primary_sniper": ["h1_m40a3"],
    "guns_primary_shotgun": ["h1_m1014"],
    "guns_secondary_pistol": ["h1_beretta", "h1_usp"],
    "guns_secondary_launcher": ["h1_rpg"],
    "guns_secondary_shotgun": [],
    "lethal": ["h1_fraggrenade"],
    "tactical": ["h1_flashgrenade"],
    "deathstreaks": [],
}
MW2 = {
    "guns_primary_assault": ["h2_m4", "h2_ak47"],
    "guns_primary_smg": ["h2_ump45"],
    "guns_primary_lmg": ["h2_rpd"],
    "guns_primary_sniper": ["h2_barrett"],
    "guns_primary_shotgun": ["h2_spas12"],
    "guns_secondary_pistol": ["h2_m9", "h2_usp"],
    "guns_secondary_launcher": ["at4"],
    "guns_secondary_shotgun": [],
    "lethal": ["h2_semtex"],
    "tactical": ["h1_flashgrenade"],
    "deathstreaks": ["specialty_copycat"],
}

CLASS_NAMES = {k: v for k, v in MWR.items()}


def allowed_refs(era):
    s = set()
    for key in GUN_LISTS + EXTRA_LISTS:
        for ref in era.get(key, []):
            if ref and ref != "none":
                s.add(ref)
    return s


def ref_of(name, allowed):
    """the script's match: the whole ref, or the ref followed by '_' (longest wins) - v16 2"""
    best = None
    for ref in allowed:
        if not name.startswith(ref):
            continue
        if len(name) != len(ref) and name[len(ref)] != "_":
            continue
        if best is None or len(ref) > len(best):
            best = ref
    return best


def default_for(ref, era):
    cls = ref  # the script passes the bare ref to _utility::getweaponclass
    key = None
    if "_assault" in cls or cls.startswith(("h1_ak47", "h2_m4", "h2_ak47")):
        key = "guns_primary_assault"
    elif "smg" in cls:
        key = "guns_primary_smg"
    elif "lmg" in cls:
        key = "guns_primary_lmg"
    elif "sniper" in cls:
        key = "guns_primary_sniper"
    elif "shotgun" in cls:
        key = "guns_primary_shotgun"
    elif "pistol" in cls:
        key = "guns_secondary_pistol"
    elif "projectile" in cls:
        key = "guns_secondary_launcher"
    if not key:
        return None
    refs = era.get(key) or []
    return refs[0] if refs else None


SPECIAL_PREFIXES = ("briefcase_bomb", "flag_", "uav_", "remote_", "airdrop_", "carepackage",
                    "iw9_throwknife", "throwknife", "gl_mp", "m203_mp", "masterkey_mp", "gp25_mp",
                    "gamemode_ball", "none")

MELEE_MARKERS = ("melee", "shovel", "karambit", "hatchet", "icepick", "sickle")

SPECIAL = {
    "briefcase_bomb_mp": "the S&D/Sab bomb",
    "flag_mp_allies": "a CTF flag",
    "flag_mp_axis": "a CTF flag",
    "uav_laptop_mp": "the UAV laptop",
    "remote_missile_mp": "the remote missile control",
    "carepackage_mp": "a care package gun",
    "iw9_throwknife_mp": "the throwing knife",
    "gl_mp": "an underbarrel launcher",
    "m203_mp": "an underbarrel launcher",
}

MODES = {
    "war": {"class_weapons": True},
    "dom": {"class_weapons": True},
    "gun": {"fixed": ["h2_m4_mp", "h2_ak47_mp"], "note": "the ladder gun is a mode gun"},
    "oic": {"fixed": ["h1_m40a3_mp"], "note": "one in the chamber gun"},
    "aon": {"fixed": ["h1_ak47_mp"], "note": "all or nothing"},
    "sas": {"fixed": ["h2_usp_mp"], "note": "sticks and stones"},
    "infect": {"fixed": ["h1_meleeblade_mp"], "note": "the infected knife"},
    "sharpshooter": {"fixed": ["h1_m40a3_mp"], "note": "the rotating gun"},
    "hunted": {"fixed": ["h1_ak47_mp"], "note": "the hunted gun"},
    "gunfight": {"fixed": ["h2_ump45_mp"], "note": "the round gun"},
    "survival": {"fixed": ["h1_m1014_mp"], "note": "the bought gun"},
}

# v19 point 2: the exact weapon of the mw2 picture - an allowed gun must never be taken away
CASES = [
    ("mw2", "war", "h2_m4_mp"),            # the MW2 preset primary: kept
    ("mw2", "war", "h2_m4_mp_silencer"),   # an allowed gun with a kit: kept
    ("mwr", "war", "h1_ak47_mp"),          # the MWR preset primary: kept
    ("mwr", "war", "h2_m4_mp"),            # an MW2 gun in era mwr: replaced
]

CLASSES = {
    "mwr_native": ["h1_ak47_mp", "h1_beretta_mp", "h1_fraggrenade_mp", "h1_meleeshovel_mp"],
    "mw2_native": ["h2_m4_mp", "h2_m9_mp", "h2_semtex_mp", "h2_colt45_mp"],
    "foreign": ["h2_ak47_mp_silencer", "h1_usp_mp", "h1_c4_mp", "h1_meleeblade_mp"],
}

EXTRA = ["gl_mp", "iw9_throwknife_mp", "carepackage_mp", "briefcase_bomb_mp",
         "flag_mp_allies", "uav_laptop_mp", "remote_missile_mp"]
# h2_m4_mp_akimbo is a CLASS gun (an allowed gun with the akimbo suffix, kept by the strict ref match
# in era mw2 and a foreign gun in era mwr) - not a mode weapon, so it is not a BUG here.


def enforce(weapons, era, mode):
    """returns [(weapon, verdict, why)] the script would take away"""
    # v16 4: a fixed-loadout mode gives its own gun, the class loadout is not in play
    if mode.get("fixed"):
        return []
    allowed = allowed_refs(era)
    out = []
    for weapon in weapons:
        if ref_of(weapon, allowed) is not None:
            continue
        # v16 3 + 5: the mode/special weapons are never replaced
        if weapon.startswith(SPECIAL_PREFIXES):
            continue
        # v16 1: melee is never stripped
        if any(marker in weapon for marker in MELEE_MARKERS):
            continue
        parts = weapon.split("_mp")
        ref = parts[0]
        replacement = default_for(ref, era)
        if weapon in SPECIAL:
            verdict, why = "BUG", "special weapon (%s) taken away" % SPECIAL[weapon]
        elif mode.get("fixed") and weapon in mode["fixed"]:
            verdict, why = "BUG", "mode gun (%s) replaced" % mode["note"]
        elif weapon.endswith("_mp") and weapon[:-3].endswith("_melee") or "melee" in weapon:
            verdict, why = "BUG", "melee stripped (no melee list)"
        elif weapon in EXTRA:
            verdict, why = "BUG", "special/mode weapon"
        else:
            verdict, why = "NORMAL", "foreign class gun -> %s" % (replacement or "removed")
        out.append((weapon, verdict, why))
    return out


def main():
    bugs = []
    for era_name, era in (("mwr", MWR), ("mw2", MW2)):
        for mode_name, mode in MODES.items():
            for cls_name, weapons in CLASSES.items():
                weapons = list(weapons)
                if mode.get("fixed"):
                    weapons = weapons + mode["fixed"]
                weapons = weapons + EXTRA
                for weapon, verdict, why in enforce(weapons, era, mode):
                    if verdict == "BUG":
                        bugs.append("%s/%s/%s: %s - %s" % (era_name, mode_name, cls_name, weapon, why))
    print("modes:", len(MODES), "| classes:", len(CLASSES), "| eras: 2")

    # the single-weapon cases (v19 point 2): the verdict the script would give
    for era_name, mode_name, weapon in CASES:
        era_table = MWR if era_name == "mwr" else MW2
        findings = enforce([weapon], era_table, MODES[mode_name])
        kept = len(findings) == 0
        expected_kept = weapon.startswith("h2_") if era_name == "mw2" else weapon.startswith("h1_")
        state = "PASS" if kept == expected_kept else "FAIL"
        print("case %-4s %-6s %-24s %s" % (era_name, mode_name, weapon, state))
        if state == "FAIL":
            bugs.append("case %s/%s: %s %s" % (era_name, mode_name, weapon,
                "was taken away" if not kept else "was kept"))
    if bugs:
        print("BUG findings (%d):" % len(bugs))
        seen = set()
        for b in bugs:
            key = b.split(": ")[1]
            if key in seen:
                continue
            seen.add(key)
            print("  -", b)
        return 1
    print("no BUG findings")
    return 0


if __name__ == "__main__":
    sys.exit(main())
