// P-new (MERGE-11 phase 1c, 21 Dec): Create-a-Class preview framing for tall equipment.
// H1's _vl_cac::getweaponavatarforwarddistance frames a model by its length (halfsize x) only.
// That fits guns and the small lethals/tacticals, but the trophy system (h2_trophy_mp) is a tall
// model (tripod), so the camera sat too close and cut it off. For equipment (category "Equipment",
// a weapon_ entity like the guns) use the largest half extent; guns and melee keep the stock rule.
vl_main()
{
	replacefunc(maps\mp\_vl_cac::getweaponavatarforwarddistance, ::getweaponavatarforwarddistance_stub);
}

getweaponavatarforwarddistance_stub(avatar, bounds)
{
	halfsize = bounds["halfsize"];
	size = halfsize[0];
	dist = 0;

	if (maps\mp\_vl_cac::isavatarameleeweapon(avatar))
	{
		dist = 3.54 * halfsize[2] + 11.492;
	}
	else
	{
		if (isdefined(avatar.category) && avatar.category == "Equipment")
		{
			if (halfsize[1] > size)
			{
				size = halfsize[1];
			}

			if (halfsize[2] > size)
			{
				size = halfsize[2];
			}
		}

		dist = 1.8325 * size + 28.587;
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
