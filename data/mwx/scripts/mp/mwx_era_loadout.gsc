// MWX era loadout: the era holds in the match (REPLY-ERA-SHOTS-1 H, integrator 24 Dec 2026).
//
// Hiding rows in the CAC is not enough: a class saved in another era still carries its guns, perks,
// equipment and streaks into a match, and a class of era hmw (ACR 6.8, MP412, Bling ...) was played
// as it was in era mw2. This script runs on the SERVER for every player - humans, bots, player 2 and
// LAN guests - and after each spawn replaces everything the era does not offer:
//   * a weapon (primary, secondary, grenade, melee) whose ref is not in the era's lists is taken away
//     and the era's first gun of the same class is given instead (same class if the era has one, else
//     the weapon is only removed);
//   * a perk the era does not list is unset;
//   * a killstreak the era does not list is dropped from the player's streaks.
// One console line per replacement: "[mwx era] <name>: <what> is not in era <era> -> <new>".
//
// Only at spawn: a gun picked up from a care package during the match stays (the mode's business).
// Era hmw returns at once - nothing of this runs there. Camo and attachments travel in the weapon
// name; a foreign gun is replaced as a whole, an allowed gun keeps the camo the class had (the CAC
// filters the camo list, so a foreign camo cannot be chosen in the era).
#include scripts\mp\mwx_era;

// the list keys of the generated era reader (tools\era\gen-era.py)
#define MWX_ERA_GUN_LISTS "guns_primary_assault", "guns_primary_smg", "guns_primary_lmg", "guns_primary_sniper", "guns_primary_shotgun", "guns_secondary_pistol", "guns_secondary_launcher", "guns_secondary_shotgun"

init()
{
    if (name() == "hmw")
        return;

    if (isdefined(level.mwx_era_loadout_ready))
        return;
    level.mwx_era_loadout_ready = 1;

    level thread watch();
}

watch()
{
    for (;;)
    {
        level waittill("connected", player);
        player thread rules();
    }
}

rules()
{
    self endon("disconnect");

    for (;;)
    {
        self waittill("spawned_player");
        // after applyloadout (the class code gives the weapons there)
        wait 0.05;
        self enforce();
    }
}

// every ref the era offers, keyed for a quick lookup
allowed_refs()
{
    set = [];
    lists = [];
    lists[lists.size] = "guns_primary_assault";
    lists[lists.size] = "guns_primary_smg";
    lists[lists.size] = "guns_primary_lmg";
    lists[lists.size] = "guns_primary_sniper";
    lists[lists.size] = "guns_primary_shotgun";
    lists[lists.size] = "guns_secondary_pistol";
    lists[lists.size] = "guns_secondary_launcher";
    lists[lists.size] = "guns_secondary_shotgun";
    lists[lists.size] = "lethal";
    lists[lists.size] = "tactical";
    lists[lists.size] = "deathstreaks";

    for (i = 0; i < lists.size; i++)
    {
        refs = list(lists[i]);
        for (j = 0; j < refs.size; j++)
        {
            if (isstring(refs[j]) && refs[j] != "none")
                set[refs[j]] = true;
        }
    }

    return set;
}

// the era ref a built weapon name belongs to ("h2_ak47_mp_silencerar" -> "h2_ak47"), else undefined
ref_of(name)
{
    set = level.mwx_era_allowed;
    refs = getarraykeys(set);
    for (i = 0; i < refs.size; i++)
    {
        ref = refs[i];
        if (getsubstr(name, 0, ref.size) == ref)
            return ref;
    }

    return undefined;
}

// the era's first gun of the class a foreign weapon belongs to, else undefined
default_for(ref)
{
    class = maps\mp\_utility::getweaponclass(ref);
    key = undefined;
    if (class == "weapon_assault")
        key = "guns_primary_assault";
    else if (class == "weapon_smg")
        key = "guns_primary_smg";
    else if (class == "weapon_heavy" || class == "weapon_lmg")
        key = "guns_primary_lmg";
    else if (class == "weapon_sniper")
        key = "guns_primary_sniper";
    else if (class == "weapon_shotgun")
        key = "guns_primary_shotgun";
    else if (class == "weapon_pistol")
        key = "guns_secondary_pistol";
    else if (class == "weapon_projectile")
        key = "guns_secondary_launcher";
    else
        return undefined;

    refs = list(key);
    if (refs.size == 0 && key == "guns_primary_shotgun")
        refs = list("guns_secondary_shotgun");
    if (refs.size == 0)
        return undefined;

    return refs[0];
}

enforce()
{
    era = name();
    if (era == "hmw")
        return;

    if (!isdefined(level.mwx_era_allowed))
        level.mwx_era_allowed = allowed_refs();

    who = self.name;
    if (!isstring(who))
        who = "player";

    // 1. weapons: primary, secondary, grenades, melee
    weapons = self getweaponslistall();
    for (i = 0; i < weapons.size; i++)
    {
        weapon = weapons[i];
        if (ref_of(weapon) != undefined)
            continue;

        // the bare ref: everything before the first "_mp" (buildweaponname appends it)
        parts = strtok(weapon, "_mp");
        ref = parts[0];
        replacement = default_for(ref);

        self takeweapon(weapon);
        if (isdefined(replacement))
        {
            built = maps\mp\gametypes\_class::buildweaponname(replacement, "none", "none", "none", []);
            self giveweapon(built);
            println("^2[mwx era] " + who + ": " + weapon + " is not in era " + era + " -> " + built);
        }
        else
        {
            println("^2[mwx era] " + who + ": " + weapon + " is not in era " + era + " -> removed");
        }
    }

    // 2. perks the era does not list
    if (isdefined(self.perks))
    {
        allowed = [];
        for (slot = 1; slot <= 3; slot++)
        {
            refs = list("perks" + slot);
            for (j = 0; j < refs.size; j++)
                allowed[refs[j]] = true;
        }

        refs = getarraykeys(self.perks);
        for (i = 0; i < refs.size; i++)
        {
            ref = refs[i];
            if (!isdefined(allowed[ref]))
            {
                self maps\mp\_utility::_unsetperk(ref);
                println("^2[mwx era] " + who + ": perk " + ref + " is not in era " + era + " -> removed");
            }
        }
    }

    // 3. killstreaks the era does not list
    if (isdefined(self.pers["killstreaks"]))
    {
        allowed = [];
        refs = list("killstreaks");
        for (j = 0; j < refs.size; j++)
            allowed[refs[j]] = true;

        streaks = self.pers["killstreaks"];
        for (i = streaks.size - 1; i >= 0; i--)
        {
            if (!isdefined(streaks[i]))
                continue;
            streak = streaks[i].streakName;
            if (isdefined(allowed[streak]))
                continue;
            println("^2[mwx era] " + who + ": killstreak " + streak + " is not in era " + era + " -> removed");
            streaks[i] = undefined;
        }
    }
}
