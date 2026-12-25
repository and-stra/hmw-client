#pragma once

#include "game/game.hpp"

namespace era_zones
{
	// the content zones an era needs, in load order (the last one wins when a name is in two zones)
	std::vector<std::string> list_for(const std::string& era);

	// XZoneInfo::allocFlags of a content zone: the era's set carries its own group flag
	int alloc_flags(const std::string& zone);

	// what the startup really loaded (patches.cpp: the era's list, a mod or the test list)
	void set_loaded(const std::vector<std::string>& zones);

	// after an era change, when the new menu is up: the virtual lobby may start again (apply ended it;
	// a start while the menu is rebuilt ends the game without a word, 25 Dec)
	void allow_virtual_lobby();

	// every DB_LoadXAssets, before the engine frees anything: copies of default assets get the content
	// of the permanent zones
	void before_zone_load(const game::XZoneInfo* zones, unsigned int count);

	// main pipeline, main menu only: the engine frees the old set and loads the set of `era`, then
	// `done` (on the main pipeline, after the database is idle again)
	void apply(const std::string& era, std::function<void()> done);
}
