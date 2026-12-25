// MWX test: the survival stations and the shop - three crates, their unlock waves, a purchase with
// and without money, and the shop dvar the Lua popup reads. Runs with mwx_survival 1.

#include mwx\tests\_test;
#include maps\mp\gametypes\_mwx_modes;
#include scripts\mp\survival_data;
#include scripts\mp\survival_enemy;

mwx_surv_shop_human()
{
    foreach (player in level.players)
    {
        if (isdefined(player) && !isbot(player) && isalive(player))
            return player;
    }

    return undefined;
}

main()
{
    test_step("the three stations");

    // the mode places them in its first seconds
    waited = 0;
    while (waited < 30 && (!isdefined(level.mwx_surv) || level.mwx_surv.stations.size < 3))
    {
        wait 0.5;
        waited = waited + 0.5;
    }

    count = 0;
    if (isdefined(level.mwx_surv) && isdefined(level.mwx_surv.stations))
        count = level.mwx_surv.stations.size;

    test_assert(count == 3, "three stations placed", "3", count);

    if (count == 3)
    {
        keys = "";
        apart = 1;

        foreach (station in level.mwx_surv.stations)
        {
            keys = keys + station["key"] + " ";

            // on the ground and inside the playable area (mwxmodes_reachable / isinside)
            if (!mwxmodes_isinside(station["origin"]))
                apart = 0;

            if (!isdefined(station["trigger"]))
                apart = 0;
        }

        test_assert(keys == "weapons equipment support ", "weapons, equipment, support", "weapons equipment support", keys);
        test_assert(apart, "every station is inside the map with a use trigger", "1", apart);

        // two stations must not sit on the same spot
        d = distance(level.mwx_surv.stations[0]["origin"], level.mwx_surv.stations[1]["origin"]);
        test_assert(d > 100, "the stations are apart", ">100", int(d));
    }

    test_step("the unlock waves");

    // nothing is open at wave 0, weapons at wave 1, equipment at 2, support at 3
    locked = 1;
    foreach (station in level.mwx_surv.stations)
    {
        if (station["open"])
            locked = 0;
    }
    test_assert(locked, "all stations start closed", "1", locked);

    maps\mp\gametypes\survival::mwx_surv_unlock_station("weapons");
    test_assert(level.mwx_surv.stations[0]["open"], "weapons opens at the end of wave 1", "1", level.mwx_surv.stations[0]["open"]);
    test_assert(!level.mwx_surv.stations[1]["open"], "equipment stays closed", "0", level.mwx_surv.stations[1]["open"]);

    maps\mp\gametypes\survival::mwx_surv_unlock_station("equipment");
    maps\mp\gametypes\survival::mwx_surv_unlock_station("support");
    test_assert(level.mwx_surv.stations[2]["open"], "air support opens at the end of wave 3", "1", level.mwx_surv.stations[2]["open"]);

    test_step("a purchase");

    player = mwx_surv_shop_human();
    test_assert(isdefined(player), "a human player", "player", "none");

    if (!isdefined(player))
    {
        test_done(0);
        return;
    }

    // ---- the reference's armory contents (survival_armories.csv) -----------------------------
    test_step("the armory of the reference");

    maps\mp\gametypes\survival::mwx_surv_addmoney(player, 6000);

    equipment = maps\mp\gametypes\survival::mwx_surv_station("equipment");
    maps\mp\gametypes\survival::mwx_surv_shop_open(equipment, player);
    list = getdvar("mwx_shop_items");
    test_assert(issubstr(list, "fraggrenade|750|"), "the frag refill is $750", "fraggrenade|750", list);
    test_assert(issubstr(list, "c4|1500|"), "C4 is $1500", "c4|1500", list);
    test_assert(issubstr(list, "armor|2000|"), "body armour is $2000", "armor|2000", list);
    test_assert(issubstr(list, "laststand|4000|"), "the self-revive is $4000", "laststand|4000", list);

    support = maps\mp\gametypes\survival::mwx_surv_station("support");
    maps\mp\gametypes\survival::mwx_surv_shop_open(support, player);
    list = getdvar("mwx_shop_items");
    test_assert(issubstr(list, "precision_airstrike|2500|"), "the airstrike is $2500", "precision_airstrike|2500", list);
    test_assert(issubstr(list, "friendly_support_delta|3000|"), "the Delta squad is $3000", "friendly_support_delta|3000", list);
    test_assert(issubstr(list, "specialty_fastreload|5000|"), "sleight of hand is $5000", "specialty_fastreload|5000", list);

    weapons = maps\mp\gametypes\survival::mwx_surv_station("weapons");
    maps\mp\gametypes\survival::mwx_surv_shop_open(weapons, player);
    list = getdvar("mwx_shop_items");
    test_assert(issubstr(list, "ammo|750|ammo"), "the ammo refill is the weapons station's first item",
        "ammo|750|ammo", list);

    // armour twice: the second one is refused before the money leaves (the reference's can_give)
    maps\mp\gametypes\survival::mwx_surv_buy(player, "armor");
    before = maps\mp\gametypes\survival::mwx_surv_money(player);
    maps\mp\gametypes\survival::mwx_surv_shop_open(equipment, player);
    maps\mp\gametypes\survival::mwx_surv_buy(player, "armor");
    test_assert(maps\mp\gametypes\survival::mwx_surv_money(player) == before, "a second armour is refused",
        before, maps\mp\gametypes\survival::mwx_surv_money(player));

    maps\mp\gametypes\survival::mwx_surv_shop_close();

    // 5000 money, open the weapons station, buy the first item through the dvar the Lua sets
    maps\mp\gametypes\survival::mwx_surv_addmoney(player, 5000);
    before = maps\mp\gametypes\survival::mwx_surv_money(player);

    station = maps\mp\gametypes\survival::mwx_surv_station("weapons");
    maps\mp\gametypes\survival::mwx_surv_shop_open(station, player);

    items = getdvar("mwx_shop_items");
    test_assert(items != "", "the shop list is written for the Lua", "text", items);

    era_guns = scripts\mp\mwx_era_gunsets::mwx_era_guns("primary");

    if (era_guns.size == 0)
        era_guns = maps\mp\gametypes\survival::mwx_surv_default_guns();

    ref = era_guns[0];
    test_assert(getdvar("mwx_shop_open") == "1", "the shop is open", "1", getdvar("mwx_shop_open"));



    setdvar("mwx_shop_buy", ref);
    waited = 0;
    while (waited < 10 && getdvar("mwx_shop_buy") != "")
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    test_assert(getdvar("mwx_shop_buy") == "", "the shop answered the buy", "", getdvar("mwx_shop_buy"));
    test_assert(maps\mp\gametypes\survival::mwx_surv_money(player) < before, "the price was taken", "<" + before, maps\mp\gametypes\survival::mwx_surv_money(player));
    test_assert(getdvar("mwx_shop_open") == "0", "the shop closed after the buy", "0", getdvar("mwx_shop_open"));

    test_step("no money, no buy");

    id = player getentitynumber();
    level.mwx_surv.money[id] = 0;
    weapon_before = player getcurrentweapon();

    maps\mp\gametypes\survival::mwx_surv_shop_open(station, player);
    setdvar("mwx_shop_buy", ref);

    waited = 0;
    while (waited < 10 && getdvar("mwx_shop_buy") != "")
    {
        wait 0.25;
        waited = waited + 0.25;
    }

    test_assert(maps\mp\gametypes\survival::mwx_surv_money(player) == 0, "money stays 0", "0", maps\mp\gametypes\survival::mwx_surv_money(player));

    test_done(1);
}
