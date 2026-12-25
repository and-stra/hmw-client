#pragma once
#include "game/game.hpp"

#include <string>

namespace stock_weapons
{
	using hash_fn = unsigned int (*)(const char*);

	// Detects the cell hash used by a string table (nullptr when none matches).
	hash_fn find_hash(const game::StringTable* table);

	// WEAPONS-1/QUEUE-19: the refs this client adds to the Create-a-Class (the MWR DLC/CoD4
	// guns, the MWR melee set and the five unreleased HMW DLC guns). The playerdata Weapon
	// enum extension gives a slot only to these (ddl_weapon_enum.cpp).
	bool in_cac_scope(const std::string& ref);

	// Appends the stock MWR (h1_*) weapon rows to HMW's weapon tables
	// (mp/statstable.csv, mp/customweapons.csv) for the weapons whose files are
	// loaded. Returns the table to use (the original when nothing is added).
	game::StringTable* patch(game::StringTable* original);
	// KNOWN-OPEN 2b (18 Dec): drop the cached tables (a vid_restart reloads every zone, often at the same address).
	void invalidate();

	// PT-FIX-3: gives the camotable rows of the loot camos their statstable GUID (the CAC camo
	// tabs filter by it). Call after the override replaced the table.
	game::StringTable* patch_camo_table(game::StringTable* table);

	// X20: the MW3 heartbeat kit on every primary. The statstable row only lists the kit; the CAC
	// and the engine also read the weapon def's attachment list, so the def gets the attachment too.
	bool is_primary_weapon(const std::string& name);
	game::WeaponDef* add_attachment(game::WeaponDef* def, game::WeaponAttachment* attachment);
	game::WeaponDef* remove_attachment(game::WeaponDef* def, game::WeaponAttachment* attachment);
	// Asks the DB for every primary def once (the lookup detour appends the kit); true when all
	// of them are loaded.
	bool patch_primary_attachments();

	// ATTACH-FIT-1 (22 Dec): the approved kit adds/removes of tasks\ATTACH-PROPOSAL.md (after its
	// "User decisions"). HMW's zones cannot be edited, so a gun whose def lives there (the stock
	// MWR guns HMW ships as h1_*, and every h2_* gun) gets its attachment list patched when the
	// def is loaded: the CAC offers a kit only when the def lists all of its attachments.
	struct attachment_fix
	{
		const char* gun;     // weapon ref without _mp
		const char* kit;     // mp/attachkits.csv ref (the stat row lists this)
		const char* attach1; // the def attachment the kit adds
		const char* attach2; // "" or the second attachment of the kit (masterkey)
	};
	const attachment_fix* attachment_adds(int& count);
	// MW2-GAPS: the 14 MW2 attachment pairs, applied only while the era is mw2 (0 rows otherwise).
	const attachment_fix* attachment_adds_mw2(int& count);
	const attachment_fix* attachment_removes(int& count);
	// Looks an attachment asset up (the caller owns the DB detour).
	using attachment_lookup = game::WeaponAttachment* (*)(const char*);
	// Appends/removes the table entries of this gun on its def.
	game::WeaponDef* patch_weapon_attachments(game::WeaponDef* def, const char* name, attachment_lookup lookup);

	// SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the heartbeat sensor, per gun.
	//   none   - the kit is not offered at all (the AW exocrossbow: def, kit list and stat row go);
	//   hidden - the kit stays and keeps its function but draws no model (nothing at the gun origin);
	//   drawn  - the sensor mounts on the gun's tag_heartbeat (the tagged mwx_ copies of h1_febsmg
	//            and h1_saw carry it on the foregrip rail, tools\zone\gen-heartbeat-models.py).
	enum class heartbeat_draw
	{
		none,
		hidden,
		drawn
	};
	heartbeat_draw heartbeat_for(const char* def_name);
	// The attachment the def has to list: nullptr = do not offer the kit, the model-less copy for
	// `hidden` (a copy of `heartbeat` with the stat-only grip's model slots), `heartbeat` itself
	// otherwise. `lookup` is the caller's attachment lookup (the DB detour belongs to the caller).
	game::WeaponAttachment* heartbeat_variant(const char* def_name, game::WeaponAttachment* heartbeat,
		attachment_lookup lookup);
}
