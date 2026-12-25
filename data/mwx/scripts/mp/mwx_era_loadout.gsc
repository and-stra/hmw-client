// MWX era loadout: the era holds in the match (REPLY-ERA-SHOTS-1 H, fixed in REPLY-ERA-SHOTS-2 1).
//
// Hiding rows in the CAC is not enough: a class saved in another era still carries its guns, perks,
// equipment and streaks into a match. This runs on the SERVER for every player - humans, bots,
// player 2 and LAN guests - after each spawn and replaces what the era does not offer.
//
// The first version took the gun away first and gave the replacement afterwards; in era mwr the
// replacement did not arrive and the player stood there with no weapon in hand. Now, per MWR's review
// and the user's picture:
//   * the replacement is GIVEN and SWITCHED TO first, the foreign weapon is taken afterwards;
//   * 0.2 s later the weapon in hand is checked; if it is not an era weapon the era's default primary
//     is given and switched to (and logged);
//   * a ref only matches when it is the whole ref or is followed by '_' ("h1_m4" must not match
//     "h1_m40a3_mp"), and the longest ref wins;
//   * melee weapons are never stripped (their list is not in the generated reader yet);
//   * the special weapons a mode puts in the hand are skipped: bomb, flags, UAV laptop, remote
//     missile, care package gun, throwing knife, and the attached launchers/shotguns (gl_mp,
//     m203_mp, masterkey_mp, gp25_mp);
//   * a fixed-loadout mode (gun, oic, aon, sas, infect, sharpshooter, hunted, gunfight, survival)
//     gives its own gun - nothing is replaced there.
// One console line per replacement: "[mwx era] <name>: <what> is not in era <era> -> <new>".
// Era hmw returns at once; a gun picked up during the match stays (spawn only).
#include scripts\mp\mwx_era;

#define MWX_ERA_HAND_DELAY 0.2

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

// a mode that gives its own gun: the class loadout is not in play
fixed_loadout_mode()
{
    switch (getdvar("g_gametype"))
    {
        case "gun":
        case "oic":
        case "aon":
        case "sas":
        case "infect":
        case "sharpshooter":
        case "hunted":
        case "gunfight":
        case "survival":
            return true;
    }

    // a virtual ref (our modes are started as war with a dvar)
    gametype = getdvar("mwx_gamemode");
    switch (gametype)
    {
        case "gun":
        case "oic":
        case "aon":
        case "sas":
        case "infect":
        case "sharpshooter":
        case "hunted":
        case "gunfight":
        case "survival":
            return true;
    }

    return false;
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
    lists[lists.size] = "guns_secondary_machine_pistol";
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

// (getsubstr takes start and END: with a length as third argument no ref ever matched, and every
// spawn lost its class guns)
// a ref matches the weapon name only as the whole ref or followed by '_' (MWR's finding 2)
ref_matches(name, ref)
{
    if (getsubstr(name, 0, ref.size) != ref)
        return false;

    if (name.size == ref.size)
        return true;

    return getsubstr(name, ref.size, ref.size + 1) == "_";
}

// the era ref a built weapon name belongs to ("h2_ak47_mp_silencerar" -> "h2_ak47"), else undefined
ref_of(name)
{
    set = level.mwx_era_allowed;
    refs = getarraykeys(set);
    best = undefined;
    for (i = 0; i < refs.size; i++)
    {
        ref = refs[i];
        if (!ref_matches(name, ref))
            continue;
        if (!isdefined(best) || ref.size > best.size)
            best = ref;
    }

    return best;
}

// the special weapons a mode puts in the hand: never replaced (MWR's finding 3 + 5)
special_weapon(name)
{
    prefixes = [];
    prefixes[prefixes.size] = "briefcase_bomb";
    prefixes[prefixes.size] = "flag_";
    prefixes[prefixes.size] = "uav_";
    prefixes[prefixes.size] = "remote_";
    prefixes[prefixes.size] = "airdrop_";
    prefixes[prefixes.size] = "carepackage";
    prefixes[prefixes.size] = "iw9_throwknife";
    prefixes[prefixes.size] = "throwknife";
    prefixes[prefixes.size] = "gl_mp";
    prefixes[prefixes.size] = "m203_mp";
    prefixes[prefixes.size] = "masterkey_mp";
    prefixes[prefixes.size] = "gp25_mp";
    prefixes[prefixes.size] = "gamemode_ball";
    prefixes[prefixes.size] = "none";

    for (i = 0; i < prefixes.size; i++)
    {
        if (getsubstr(name, 0, prefixes[i].size) == prefixes[i])
            return true;
    }

    return false;
}

// the bare ref of a built name ("h2_ak47_mp_silencerar" -> "h2_ak47")
bare_ref(name)
{
    for (i = 0; i + 3 <= name.size; i++)
    {
        if (getsubstr(name, i, i + 3) == "_mp")
            return getsubstr(name, 0, i);
    }

    return name;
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
    else if (class == "weapon_melee")
        return undefined;   // melee is never replaced (its list is not in the reader yet)
    else
        return undefined;

    refs = list(key);
    if (refs.size == 0 && key == "guns_primary_shotgun")
        refs = list("guns_secondary_shotgun");
    if (refs.size == 0)
        return undefined;

    return refs[0];
}

era_default_primary()
{
    refs = list("guns_primary_assault");
    if (refs.size == 0)
        refs = list("guns_primary_smg");
    if (refs.size == 0)
        refs = list("guns_primary_shotgun");
    if (refs.size == 0)
        refs = list("guns_primary_lmg");
    if (refs.size == 0)
        return undefined;

    return refs[0];
}

give_and_switch(ref, who, why)
{
    built = maps\mp\gametypes\_class::buildweaponname(ref, "none", "none", "none", []);
    self giveweapon(built);
    self switchtoweapon(built);
    println("^2[mwx era] " + who + ": " + why + " -> gave " + built);
    return built;
}

enforce()
{
    era = name();
    if (era == "hmw")
        return;

    // a fixed-loadout mode gives its own gun (MWR's finding 4)
    if (fixed_loadout_mode())
        return;

    if (!isdefined(level.mwx_era_allowed))
        level.mwx_era_allowed = allowed_refs();

    who = self.name;
    if (!isstring(who))
        who = "player";

    // 1. weapons: give + switch the replacement FIRST, take the foreign one afterwards
    weapons = self getweaponslistall();
    for (i = 0; i < weapons.size; i++)
    {
        weapon = weapons[i];
        if (special_weapon(weapon))
            continue;

        if (isdefined(ref_of(weapon)))
            continue;

        ref = bare_ref(weapon);

        // melee weapons are never stripped
        if (maps\mp\_utility::getweaponclass(ref) == "weapon_melee")
            continue;

        replacement = default_for(ref);
        if (isdefined(replacement))
        {
            built = maps\mp\gametypes\_class::buildweaponname(replacement, "none", "none", "none", []);
            self giveweapon(built);
            self switchtoweapon(built);
            self takeweapon(weapon);
            println("^2[mwx era] " + who + ": " + weapon + " is not in era " + era + " -> " + built);
        }
        else
        {
            self takeweapon(weapon);
            println("^2[mwx era] " + who + ": " + weapon + " is not in era " + era + " -> removed");
        }
    }

    // 2. the weapon in hand, 0.2 s later: if it is not an era weapon, give the era's default primary
    self thread check_hand(era, who);

    // 3. perks the era does not list
    if (isdefined(self.perks))
    {
        allowed = [];
        for (slot = 1; slot <= 3; slot++)
        {
            refs = list("perks" + slot);
            for (j = 0; j < refs.size; j++)
                allowed[refs[j]] = true;
        }

        // UAV Jammer: a class stores it under the table's name
        if (isdefined(allowed["specialty_gpsjammer"]))
            allowed["specialty_radarimmune"] = true;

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

    // 4. killstreaks the era does not list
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

check_hand(era, who)
{
    wait MWX_ERA_HAND_DELAY;

    if (!isplayer(self))
        return;

    weapon = self getcurrentweapon();
    if (!isstring(weapon) || weapon == "")
        return;

    if (special_weapon(weapon) || isdefined(ref_of(weapon)))
        return;

    ref = bare_ref(weapon);
    if (maps\mp\_utility::getweaponclass(ref) == "weapon_melee")
        return;

    replacement = era_default_primary();
    if (!isdefined(replacement))
        return;

    built = maps\mp\gametypes\_class::buildweaponname(replacement, "none", "none", "none", []);
    self giveweapon(built);
    self switchtoweapon(built);
    println("^2[mwx era] " + who + ": nothing in hand after the swap (" + weapon +
        ") -> gave " + built);
}
