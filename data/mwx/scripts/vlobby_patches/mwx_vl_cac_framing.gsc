// P27 (MERGE-11 phase 1c, 21 Dec): Create-a-Class preview framing for tall equipment.
// H1's _vl_cac::getweaponavatarforwarddistance frames a weapon by its length (halfsize x) and a
// melee weapon by its height (halfsize z). Equipment uses the length rule, which fits the small
// lethals/tacticals but not the trophy system (h2_trophy_mp, a 44-unit tripod): the camera sat
// too close and cut it off. Equipment (category "Equipment", a weapon_ entity like the guns) now
// takes the larger of the two stock rules, so a tall item is framed by its height and the small
// ones keep their stock distance. Guns, melee and perks are unchanged.
vl_main()
{
	replacefunc(maps\mp\_vl_cac::getweaponavatarforwarddistance, ::getweaponavatarforwarddistance_stub);
}

getweaponavatarforwarddistance_stub(avatar, bounds)
{
	halfsize = bounds["halfsize"];
	dist = 0;

	if (maps\mp\_vl_cac::isavatarameleeweapon(avatar))
	{
		dist = 3.54 * halfsize[2] + 11.492;
	}
	else
	{
		dist = 1.8325 * halfsize[0] + 28.587;

		if (isdefined(avatar.category) && avatar.category == "Equipment")
		{
			by_height = 3.54 * halfsize[2] + 11.492;
			if (by_height > dist)
			{
				dist = by_height;
			}
		}
	}

	if (maps\mp\_vl_cac::isavataraperk(avatar))
	{
		dist = dist + 20;
	}

	if (maps\mp\_vl_cao::iscollectionsmenuactive())
	{
		dist = dist + 15;
	}

	return dist;
}
