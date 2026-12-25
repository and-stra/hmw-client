// MWX test: every valid attachment (singly) and the first/last camo of the ported weapons.
//
// The attachment list is the one the CAC reads - maps\mp\_utility::getweaponattachmentarrayfromstats
// (the statstable attachment columns) - so a row that lists an attachment whose asset is missing
// fails here. Camos use the name the class script builds (<ref>_mp_camoNNN, see
// data\mwx\scripts\mp_patches\aw_weapons.gsc) and the stock mp/camoTable.csv indices.
//
// One entry per group in tests.json drives this through dvars:
//   mwx_test_group    primary | hmwdlc | melee   (the default weapon list)
//   mwx_test_weapons  comma list of base refs, overrides the group list
//   mwx_test_camos    comma list of camo indices, default "1,368" (none is always checked)
//   mwx_test_bots     bots to spawn (the runner does that); the test uses the host/bot player

#include mwx\tests\_test;

mwr_variant_list(group)
{
    if (group == "hmwdlc")
    {
        // the HMW DLC weapons (hmw_dlc part of hmw_weapons, zone_source\hmw_weapons\hmw_dlc.csv)
        return [
            "h2_aac", "h2_as50", "h2_cm901", "h2_d25s", "h2_fmg9", "h2_g36c",
            "h2_iw5acr", "h2_ksg", "h2_l118a", "h2_m320", "h2_m4", "h2_mp412", "h2_mp5", "h2_mp7",
            "h2_msr", "h2_p226", "h2_pkm", "h2_pm9", "h2_usr"
        ];
    }

    if (group == "melee")
    {
        return [
            "h1_meleeapr1", "h1_meleeapr2", "h1_meleeapr4",
            "h1_meleeaug1", "h1_meleeaug2", "h1_meleeaug3", "h1_meleeaug4",
            "h1_meleebayonet", "h1_meleeblade",
            "h1_meleefeb1", "h1_meleefeb2", "h1_meleefeb3", "h1_meleefeb4",
            "h1_meleegladius", "h1_meleehatchet", "h1_meleeicepick",
            "h1_meleejun1", "h1_meleejun2", "h1_meleejun3",
            "h1_meleepaddle", "h1_meleeshovel", "h1_meleesickle"
        ];
    }

    // the MWR stock DLC guns and the CoD4 guns (mwr.md scope)
    return [
        "h1_xmlar", "h1_aprast", "h1_augast", "h1_febsmg", "h1_aprsmg", "h1_augsmg",
        "h1_junlmg", "h1_kam12", "h1_junsnp", "h1_aprpst", "h1_augpst",
        "h1_g3", "h1_m14", "h1_mp44", "h1_skorpion", "h1_m60e4", "h1_saw",
        "h1_dragunov", "h1_remington700",
        // GUNS (25 Dec): the four MWR patch guns back in era mwr (mwr_feb part of mwx_weapons)
        "h1_feblmg", "h1_junsho", "h1_febsnp", "h1_janpst"
    ];
}

mwr_camo_suffix(camo)
{
    if (camo < 10)
        return "_camo00" + camo;
    if (camo < 100)
        return "_camo0" + camo;

    return "_camo" + camo;
}

mwr_first_player()
{
    foreach (player in level.players)
    {
        if (!isdefined(player.team) || !isalive(player))
            continue;

        return player;
    }

    return undefined;
}

// gives `name`, checks the inventory and (for guns) the clip, then frees the slot again
mwr_check_variant(player, name, label, is_gun)
{
    player giveweapon(name);
    wait 0.15;

    has = player hasweapon(name);
    clip = 0;
    if (is_gun)
        clip = player getweaponammoclip(name);

    player takeweapon(name);
    wait 0.1;

    if (!has || (is_gun && clip <= 0))
    {
        test_log("FAIL " + label + " (" + name + "): has=" + has + " clip=" + clip);
        return 0;
    }

    return 1;
}

main()
{
    test_step("wait for the spawned player");
    spawned = test_wait_players(1, 90);
    test_assert(spawned >= 1, "a player spawned", ">=1", spawned);

    p = mwr_first_player();
    test_assert(isdefined(p), "a player to test with", "present", isdefined(p));
    if (!isdefined(p))
    {
        test_done(0);
        return;
    }

    group = getdvar("mwx_test_group", "primary");
    weapons = mwr_variant_list(group);

    override = getdvar("mwx_test_weapons", "");
    if (isdefined(override) && override != "")
        weapons = strtok(override, ",");

    camos = strtok(getdvar("mwx_test_camos", "1,368"), ",");
    is_melee = (group == "melee");

    test_step("weapon variants (" + group + ")");

    foreach (ref in weapons)
    {
        if (!isdefined(ref) || ref == "")
            continue;

        base = ref + "_mp";
        is_gun = !is_melee;

        // melee weapons have no clip; the plain give below is their asset check
        if (is_gun)
        {
            clip = weaponclipsize(base);
            test_assert(clip > 0, ref + ": weapon asset", ">0", clip);
            if (clip <= 0)
                continue;
        }

        // the name the class script builds for a class without attachment/camo. MWR snipers add
        // their furniture-kit scope by design (mwr.md), so this is logged, not asserted.
        name = maps\mp\gametypes\_class::buildweaponname(ref, "none", "none", 0, []);
        test_log(ref + " plain name: " + name);

        // the plain weapon, and the first/last camo
        ok = 0;
        bad = 0;
        if (mwr_check_variant(p, base, ref + " plain", is_gun))
            ok++;
        else
            bad++;

        foreach (camo in camos)
        {
            if (!isdefined(camo) || camo == "")
                continue;

            index = int(camo);
            if (index <= 0)
                continue;

            variant = base + mwr_camo_suffix(index);
            if (is_gun)
            {
                if (mwr_check_variant(p, variant, ref + " camo " + index, 1))
                    ok++;
                else
                    bad++;
            }
            else
            {
                // melee camos are not a CAC feature; log them for the audit, do not fail the test
                p giveweapon(variant);
                wait 0.1;
                test_log("melee camo " + index + " " + ref + ": has=" + p hasweapon(variant));
                p takeweapon(variant);
            }
        }

        attachments = maps\mp\_utility::getweaponattachmentarrayfromstats(ref);
        // QUEUE-18 7c: the CAC takes a weapon's attachment list from mp/attachkits.csv +
        // Engine.DoesWeaponSupportAttachment (ui_scripts\mp\create_a_class\utils.lua:9-20), not
        // from the statstable columns above. A dvar list overrides the row for that check.
        override_att = getdvar("mwx_test_attachments", "");
        if (isdefined(override_att) && override_att != "")
            attachments = strtok(override_att, ",");

        count = 0;
        att_names = "";
        foreach (attachment in attachments)
        {
            if (!isdefined(attachment) || attachment == "" || attachment == "none")
                continue;

            count++;
            att_names = att_names + attachment + " ";
            variant = base + "_" + attachment;
            if (mwr_check_variant(p, variant, ref + " " + attachment, is_gun))
                ok++;
            else
                bad++;
        }

        test_log(ref + " attachments: " + att_names);

        test_log(ref + ": " + count + " attachments, " + ok + " variants ok, " + bad + " bad");
        test_assert(bad == 0, ref + ": every variant gives a weapon", "0 bad", bad);
    }

    test_done(1);
}
