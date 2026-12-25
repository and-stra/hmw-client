#pragma once

namespace weapon
{
	void clear_modifed_enums();

	// the menu's part of the def patches (the class editor asks the defs for the sensor kit); a match
	// runs all of them at its precache. For the era switch, which undoes them (asset_journal.hpp).
	void patch_frontend_defs();
}