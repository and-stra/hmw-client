#pragma once
#include "game/game.hpp"

namespace attach_kits
{
	// MWX (6 Dec 2026): HMW's mp/attachkits.csv has only two MWR kits (reflexmwr, acogmwr), so the
	// MWR DLC guns showed nothing but a red dot and an ACOG in Create-a-Class although their weapon
	// defs list silencermwr, gripmwr, glmwr, holosightmwr, ... (Cac.GetValidAttachKits offers a kit
	// only when Engine.DoesWeaponSupportAttachment is true for its attach names). Adds one row per
	// missing MWR attachment, copied from the matching HMW kit (text, icon, GUID, stats).
	game::StringTable* patch_stringtable(game::StringTable* original);
	// KNOWN-OPEN 2b (18 Dec): drop the cached table (a vid_restart reloads every zone, often at the same address).
	void invalidate();
}
