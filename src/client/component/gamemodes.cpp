#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "dvars.hpp"
#include "party.hpp"
#include "scripting.hpp"
#include "localized_strings.hpp"
#include "scheduler.hpp"
#include "stock_weapons.hpp"
#include "mods.hpp"
#include "component/gsc/script_loading.hpp"
#include "component/ui_scripting.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"
#include "game/scripting/execution.hpp"

#include "gamemodes.hpp"
#include "era.hpp"

#include <utils/memory.hpp>
#include <utils/compression.hpp>
#include <utils/io.hpp>
#include <utils/hook.hpp>
#include <utils/string.hpp>
#include <utils/cryptography.hpp>

#include <algorithm>
#include <cstring>
#include <cctype>
#include <cstdint>
#include <map>
#include <mutex>
#include <string>
#include <vector>

namespace gamemodes
{
	namespace
	{
		constexpr mode modes[] =
		{
			{"ph", "war", 9, 0, "MWX_GAMETYPE_PH", "MWX_GAMETYPE_PH_DESC"},
			{"mprops", "war", 9, 1, "MWX_GAMETYPE_MPROPS", "MWX_GAMETYPE_MPROPS_DESC"},
			{"slasher", "war", 2, 0, "MWX_GAMETYPE_SLASHER", "MWX_GAMETYPE_SLASHER_DESC"},
			{"rpg", "war", 6, 0, "MWX_GAMETYPE_RPG", "MWX_GAMETYPE_RPG_DESC"},
		};

		// Real extra gametypes (own GSC script, no translation): whitelist + table row if missing.
		struct extra_gametype
		{
			const char* ref;
			const char* template_ref; // gametypesTable row to copy image/flags from
			const char* name;
			const char* desc;
			// gametypesTable column 5 = class choice allowed (_utility::allowclasschoice). Fixed-loadout
			// modes need "0" like Infected: otherwise players and bots pick a custom class and
			// bypassclasschoicefunc (the gamemode loadout) never runs. nullptr = keep the template's value.
			const char* class_choice = nullptr;
			// gametypesTable column 4 = team choice allowed (_utility::allowteamchoice). "0" makes
			// _playerlogic assign the team itself (level.autoassign) instead of opening the team menu:
			// survival players always hold the map's ally army, and a second (split-screen) player
			// joins without a team screen. nullptr = keep the template's value.
			const char* team_choice = nullptr;
		};

		constexpr extra_gametype extra_gametypes[] =
		{
			{"infect", "war", "MPUI_INFECT", "MENU_INFECT_DESC"},
			{"dz", "koth", "MPUI_DZ", "MWX_GAMETYPE_DZ_DESC"},
			{"oic", "dm", "MWX_GAMETYPE_OIC", "MWX_GAMETYPE_OIC_DESC", "0"},
			{"aon", "dm", "MWX_GAMETYPE_AON", "MWX_GAMETYPE_AON_DESC", "0"},
			{"cranked", "war", "MWX_GAMETYPE_CRANKED", "MWX_GAMETYPE_CRANKED_DESC"},
			// R4: the five new party modes (own scripts in data/mwx/maps/mp/gametypes)
			{"sharpshooter", "war", "MWX_GAMETYPE_SHRP", "MWX_GAMETYPE_SHRP_DESC", "0"},
			{"reinforce", "dom", "MWX_GAMETYPE_REINFORCE", "MWX_GAMETYPE_REINFORCE_DESC"},
			{"srescue", "sd", "MWX_GAMETYPE_SRESCUE", "MWX_GAMETYPE_SRESCUE_DESC"},
			{"mugger", "dm", "MWX_GAMETYPE_MUGGER", "MWX_GAMETYPE_MUGGER_DESC"},
			{"arena", "war", "MWX_GAMETYPE_ARENA", "MWX_GAMETYPE_ARENA_DESC"},
			// Sticks and Stones: native gametype (part C). It used to be the mods/sticksandstones
			// PoC; the mod is gone and the crossbow comes from hmw_weapons.ff (aw_crossbow part).
			{"sas", "dm", "MWX_GAMETYPE_SAS", "MWX_GAMETYPE_SAS_DESC", "0"},
			// PARALLEL-3: Gunfight, Gridiron, Hunted (own scripts in data/mwx/maps/mp/gametypes)
			{"gunfight", "war", "MWX_GAMETYPE_GUNFIGHT", "MWX_GAMETYPE_GUNFIGHT_DESC", "0"},
			{"gridiron", "ctf", "MWX_GAMETYPE_GRIDIRON", "MWX_GAMETYPE_GRIDIRON_DESC"},
			{"hunted", "war", "MWX_GAMETYPE_HUNTED", "MWX_GAMETYPE_HUNTED_DESC", "0"},
			// survival prototype: only offered with mwx_survival 1 (see all_extra_gametypes).
			// Team choice off: the mode assigns every player to the map's ally army itself
			// (level.autoassign, survival.gsc), so player 2 joins without the team menu.
			{"survival", "war", "MWX_GAMETYPE_SURVIVAL", "MWX_GAMETYPE_SURVIVAL_DESC", "0", "0"},
		};

		// built-in extra gametypes + the ones the loaded mod declares in its mod.json
		std::vector<extra_gametype> all_extra_gametypes()
		{
			std::vector<extra_gametype> result(std::begin(extra_gametypes), std::end(extra_gametypes));
			for (const auto& g : mods::get_gametypes())
			{
				result.push_back({g.ref.data(), g.template_ref.data(), g.name_key.data(), g.desc_key.data(),
					g.class_choice ? nullptr : "0"});
			}

			// the survival gametype stays registered even with mwx_survival 0: the menu never lists it
			// (it is not in the party list) and its script is a plain Team Deathmatch then. Gating it
			// here meant a command line that set mwx_survival before the table was built lost the ref
			// (MAIN first run: "started as war").

			return result;
		}

		// ERA-CONTRACT E5b (MODES): the modes an era hides. `mwx_hidden_modes` is a space-separated
		// list of gametype refs; the era switch sets it (empty = era hmw, nothing hidden). A hidden
		// ref is left out of the gametype whitelist and the gametype table, so the menu, the map
		// vote, the rotation and a server config cannot offer or start it. Changing the dvar drops
		// the cached copies, so the next lookup rebuilds them.
		bool is_hidden(const char* ref)
		{
			if (!ref || !*ref)
			{
				return false;
			}

			const auto* dvar = game::Dvar_FindVar("mwx_hidden_modes");
			if (!dvar || !dvar->current.string)
			{
				return false;
			}

			const std::string list = dvar->current.string;
			std::string::size_type pos = 0;
			while (pos < list.size())
			{
				while (pos < list.size() && std::isspace(static_cast<unsigned char>(list[pos])))
				{
					++pos;
				}

				auto end = pos;
				while (end < list.size() && !std::isspace(static_cast<unsigned char>(list[end])))
				{
					++end;
				}

				if (end > pos && list.compare(pos, end - pos, ref) == 0)
				{
					return true;
				}

				pos = end;
			}

			return false;
		}

		struct objective_string
		{
			const char* ref;
			const char* text;
		};

		constexpr objective_string objectives[] =
		{
			{"ph", "Props hide, hunters seek. Survive the round or find every prop."},
			{"mprops", "Props hunt the soldiers. Eliminate every soldier to win."},
			{"slasher", "Survive the Slasher, or take the Slasher down."},
			{"rpg", "Gain points by eliminating enemy players. RPGs only."},
			{"oic", "Gain points by eliminating enemy players. Every kill gives one round. Three lives."},
			{"aon", "Empty pistol and a throwing knife. Reach 20 kills without dying for the bonus."},
			{"cranked", "Gain points by eliminating enemy players. Kills make you Cranked: keep killing to stay alive."},
			{"sharpshooter", "Team deathmatch. Everyone carries the same weapon; it rotates every 45 seconds. Kills at 5, 10 and 15 give a perk."},
			{"reinforce", "Rounds, one life. Capture the point to respawn your dead teammates, or eliminate the enemy team."},
			{"srescue", "Rounds, one life. A dead player drops a tag: a teammate revives by taking it, an enemy confirms the kill. Eliminate the enemy team."},
			{"mugger", "Free-for-all. Kills drop tags: grab them to bank them. Melee kills steal the victim's banked tags. 30 tags."},
			{"arena", "Rounds, one life. A neutral flag appears when the clock runs down or a team is down to one: capture it to win the round."},
			{"gunfight", "2v2, rounds with one life. All four players share one random loadout. When the clock runs out the overtime flag decides, or the team with more health."},
			{"gridiron", "One ball, two goals. Carry it in for 7, throw it in for 3. The carrier cannot shoot. 50 points."},
			{"hunted", "A pistol with one magazine and a knife. Weapons come from timed drops and carry one magazine. 65 kills."},
		};

		// Item 6: HMW's frontend localization table has no stock OBJECTIVES_* entries (they load
		// with the MP gametype zones). The private-match UI and the in-game mode display build
		// "OBJECTIVES_<gametype>" and "OBJECTIVES_<gametype>_SCORE" from the lowercase ref, so in
		// the frontend those keys came back raw ("OBJECTIVES_war_SCORE"). Register the stock texts
		// here as well; &&1 is the score-limit argument the UI passes. The texts are the strings
		// the engine itself shows in game. Also keeps SAS/Infected/Drop Zone covered when their
		// gametype zones (and the mod's lowercase strings) are not loaded.
		struct stock_objective
		{
			const char* ref;
			const char* text;
			const char* score;
			const char* hint;
		};

		constexpr stock_objective stock_objectives[] =
		{
			{"war", "Gain points by eliminating enemy players.",
				"Gain points by eliminating enemy players.  First team to &&1 wins.",
				"Eliminate enemy players."},
			{"dm", "Gain points by eliminating other players.",
				"Gain points by eliminating other players.  First player to &&1 points wins.",
				"Eliminate other players."},
			{"dom", "Capture and defend the flags.",
				"Capture and defend the flags.  First team to &&1 wins.",
				"Capture the flags and defend them."},
			{"sd", "Take turns destroying and defending A and B bomb sites.",
				"Take turns destroying and defending A and B bomb sites.",
				"Destroy target A or B."},
			{"sab", "Recover the explosives and plant them at the enemy target, while protecting your own.",
				"Recover the explosives and plant them at the enemy target, while protecting your own. First team to &&1 wins.",
				"Destroy the enemy target."},
			{"koth", "Gain points by holding the headquarters.",
				"Gain points by holding the headquarters.  First team to &&1 points wins.",
				"Hold the headquarters."},
			{"ctf", "Gain points by stealing the enemy flag and then touching your flag at your base.",
				"Gain points by stealing the enemy flag and then touching your flag at your base. First team with &&1 captures wins.",
				"Capture the enemy flag."},
			{"dd", "Teams alternate in attacking and defending two bomb sites, both of which must be destroyed by the attacking team equipped with bombs.",
				"Teams alternate in attacking and defending two bomb sites, both of which must be destroyed by the attacking team equipped with bombs.",
				"Destroy targets A and B."},
			{"conf", "Recover Dog Tags to score for your team and deny enemy scores.",
				"Recover Dog Tags to score for your team and deny enemy score.  First team to &&1 wins.",
				"Recover Dog Tags for the win."},
			{"hp", "Capture and hold the hardpoints.",
				"Capture the Hardpoint and hold it to score points. First team to &&1 points wins.",
				"Hardpoint location will move after set amount of time."},
			{"gun", "Kill players with your weapon to advance to the next weapon.",
				"Kill players with your weapon to advance to the next weapon. First to get a kill with all &&1 weapons wins.",
				"Eliminate other players."},
			// MWX gametypes whose own strings are registered uppercase by the mode scripts; the UI
			// builds the lowercase ref. Keep both texts the same in every case.
			{"sas", "Get kills with the crossbow and the knife.",
				"Highest score when the time runs out wins.",
				"A throwing knife kill or a suicide resets the score to 0."},
			{"infect", "Survivors: stay alive. Infected: infect the survivors.",
				"Infect everyone, or survive the game to win.",
				"Survivors: stay alive. Infected: infect the survivors."},
			{"dz", "Hold the Drop Zone for Team Points and Care Packages. First team to 7500 points wins",
				"Hold the Drop Zone for Team Points and Care Packages. First team to 7500 points wins",
				"Get to the Drop Zone!"},
			// NIGHT2-MODES (23 Dec 2026): the three new modes have no gametype zone, so their
			// OBJECTIVES_* keys exist nowhere and the in-game objective line showed the raw key.
			{"gunfight", "2v2, one life per round. Everyone carries the same loadout.",
				"2v2, one life per round. First team to win &&1 rounds wins.",
				"Eliminate the enemy team, or capture the overtime flag."},
			{"gridiron", "Carry the ball into the enemy goal for 7 points, or throw it in for 3.",
				"Carry the ball into the enemy goal for 7 points, or throw it in for 3. First team to &&1 points wins.",
				"Take the ball to the enemy goal."},
			{"survival", "Survive the waves. Money per kill, a break between waves.", "Survive the waves.", "Survive the waves."},
			{"hunted", "Eliminate enemy players. Weapons come from timed drops and carry one magazine.",
				"Eliminate enemy players. First team to &&1 kills wins.",
				"Eliminate enemy players and take the weapons from the drops."},
		};

		void override_both_cases(const std::string& key, const char* value)
		{
			localized_strings::override(key, value);

			std::string upper = key;
			std::transform(upper.begin(), upper.end(), upper.begin(),
				[](const unsigned char c) { return static_cast<char>(std::toupper(c)); });
			if (upper != key)
			{
				localized_strings::override(upper, value);
			}
		}

		constexpr auto gametype_list = "maps/mp/gametypes/_gametypes.txt";
		constexpr auto gametype_table = "mp/gametypesTable.csv";

		bool equals_ignore_case(const char* a, const char* b)
		{
			if (!a || !b)
			{
				return false;
			}

			for (; *a && *b; ++a, ++b)
			{
				if (std::tolower(static_cast<unsigned char>(*a)) != std::tolower(static_cast<unsigned char>(*b)))
				{
					return false;
				}
			}

			return *a == *b;
		}

		std::mutex cache_mutex;
		utils::memory::allocator allocator;

		game::RawFile* cached_rawfile_original = nullptr;
		game::RawFile* cached_rawfile = nullptr;

		struct cached_table_t
		{
			game::StringTable* original = nullptr;
			game::StringTable* result = nullptr;
			bool done = false;
		} cached_table;

		game::RawFile* build_rawfile(game::RawFile* original)
		{
			std::string data;
			if (original->compressedLen > 0)
			{
				const std::string compressed(original->buffer, static_cast<size_t>(original->compressedLen));
				data = utils::compression::zlib::decompress(compressed);
				if (data.empty())
				{
					return nullptr;
				}
			}
			else
			{
				data.assign(original->buffer, static_cast<size_t>(original->len));
			}

			if (!data.empty() && data.back() != '\n')
			{
				data.push_back('\n');
			}

			std::vector<std::string> listed;
			{
				std::string line;
				for (const auto c : data)
				{
					if (c == '\n' || c == '\r')
					{
						if (!line.empty()) listed.push_back(line);
						line.clear();
					}
					else
					{
						line.push_back(c);
					}
				}
				if (!line.empty()) listed.push_back(line);
			}

			const auto append = [&](const char* ref)
			{
				if (std::find(listed.begin(), listed.end(), ref) == listed.end())
				{
					data += ref;
					data.push_back('\n');
					listed.emplace_back(ref);
				}
			};

			// The engine keeps at most 32 gametypes of this list (0x1CE3B0: 0x1080 bytes / 0x84 per
			// entry) and drops the rest without a word: with HMW's own refs in front, the last of ours
			// (survival) fell off and a survival start became war. Survival goes first; the count is
			// logged below.
			append("survival");

			for (const auto& m : modes)
			{
				if (!is_hidden(m.ref))
				{
					append(m.ref);
				}
			}

			for (const auto& g : all_extra_gametypes())
			{
				if (!is_hidden(g.ref))
				{
					append(g.ref);
				}
			}

			constexpr auto max_gametypes = 32u;
			if (listed.size() > max_gametypes)
			{
				std::string lost;
				for (auto i = static_cast<size_t>(max_gametypes); i < listed.size(); ++i)
				{
					lost += " " + listed[i];
				}
				console::warn("[gamemodes] %zu gametypes listed, the engine keeps %u - lost:%s\n",
					listed.size(), max_gametypes, lost.data());
			}

			auto* result = allocator.allocate<game::RawFile>();
			*result = *original;
			result->len = static_cast<int>(data.size());

			if (original->compressedLen > 0)
			{
				const auto compressed = utils::compression::zlib::compress(data);
				result->compressedLen = static_cast<int>(compressed.size());
				result->buffer = allocator.duplicate_string(compressed);
			}
			else
			{
				result->compressedLen = 0;
				auto* buffer = allocator.duplicate_string(data);
				buffer[data.size()] = '\0';
				result->buffer = buffer;
			}

			return result;
		}

		game::StringTable* build_stringtable(game::StringTable* original)
		{
			if (original->columnCount < 3 || original->rowCount < 1)
			{
				return nullptr;
			}

			const auto hash = stock_weapons::find_hash(original);
			if (!hash)
			{
				console::warn("gamemodes: cannot work out the cell hash of %s, not adding\n", gametype_table);
				return nullptr;
			}

			const auto cols = original->columnCount;
			const auto old_rows = original->rowCount;

			const auto row_of = [&](const char* ref) -> int
			{
				for (auto r = 0; r < old_rows; ++r)
				{
					const auto* id = original->values[static_cast<size_t>(r) * cols].string;
					if (id && std::strcmp(id, ref) == 0)
					{
						return r;
					}
				}
				return -1;
			};

			struct new_row
			{
				const char* ref;
				int template_row;
				const char* name;
				const char* desc;
				const char* class_choice;
				const char* team_choice;
			};

			std::vector<new_row> rows;
			const auto war_row = row_of("war");
			if (war_row < 0)
			{
				return nullptr;
			}

			for (const auto& m : modes)
			{
				if (!is_hidden(m.ref) && row_of(m.ref) < 0)
				{
					rows.push_back({m.ref, war_row, m.name, m.desc, nullptr, nullptr});
				}
			}

			for (const auto& g : all_extra_gametypes())
			{
				if (is_hidden(g.ref))
				{
					continue;
				}

				if (row_of(g.ref) < 0)
				{
					const auto template_row = row_of(g.template_ref);
					rows.push_back({g.ref, template_row >= 0 ? template_row : war_row, g.name, g.desc,
						g.class_choice, g.team_choice});
				}
			}

			if (rows.empty())
			{
				return nullptr;
			}

			const auto new_rows = old_rows + static_cast<int>(rows.size());

			auto* result = allocator.allocate<game::StringTable>();
			*result = *original;
			result->rowCount = new_rows;
			result->values = allocator.allocate_array<game::StringTableCell>(static_cast<size_t>(cols) * new_rows);
			std::memcpy(result->values, original->values, sizeof(game::StringTableCell) * cols * old_rows);

			// Refs whose row already exists in the stock table (e.g. "mugger") keep the stock
			// description key, and that key has no text in HMW's localization -> empty description.
			// Give every MWX-owned ref its own description, existing row or not.
			const auto fill_desc = [&](const char* ref, const char* desc)
			{
				if (!desc)
				{
					return;
				}

				const auto row_index = row_of(ref);
				if (row_index < 0)
				{
					return;
				}

				auto& cell = result->values[static_cast<size_t>(row_index) * cols + 2];
				cell.string = allocator.duplicate_string(desc);
				cell.hash = static_cast<int>(hash(desc));
			};

			for (const auto& m : modes)
			{
				fill_desc(m.ref, m.desc);
			}

			for (const auto& g : all_extra_gametypes())
			{
				fill_desc(g.ref, g.desc);
			}

			for (size_t n = 0; n < rows.size(); ++n)
			{
				const auto& row = rows[n];
				for (auto c = 0; c < cols; ++c)
				{
					const auto& src = original->values[static_cast<size_t>(row.template_row) * cols + c];
					const char* text = src.string ? src.string : "";
					if (c == 0)
					{
						text = row.ref;
					}
					else if (c == 1)
					{
						text = row.name;
					}
					else if (c == 2)
					{
						text = row.desc;
					}
					else if (c == 5 && row.class_choice)
					{
						text = row.class_choice;
					}
					else if (c == 4 && row.team_choice)
					{
						text = row.team_choice;
					}

					auto& cell = result->values[static_cast<size_t>(old_rows + static_cast<int>(n)) * cols + c];
					cell.string = allocator.duplicate_string(text);
					cell.hash = static_cast<int>(hash(text));
				}
			}

			return result;
		}
	}

	const mode* find(const std::string& ref)
	{
		for (const auto& m : modes)
		{
			if (ref == m.ref)
			{
				return &m;
			}
		}

		return nullptr;
	}

	namespace
	{
		bool on_map(const char* mapname)
		{
			const auto* dvar = game::Dvar_FindVar("mapname");
			return dvar && dvar->current.string && std::strcmp(dvar->current.string, mapname) == 0;
		}

		// R1: H1's war.gsc main() registers its watched rule dvars as scr_<level.gametype>_*
		// (getdvarint(name, default) at registration time). A party ref ("ph", "mprops",
		// "slasher") has no engine-registered scr_<ref>_* dvars, so war.gsc saw the default 0:
		// numlives 0 = unlimited lives, and a Prop Hunt round could never end by elimination.
		// Create/overwrite the rule dvars with the mode's own setupdvars() values before the map
		// loads. Numeric dvars can be registered late (the string-dvar crash does not apply).
		void set_rule_int(const char* name, const int value, const int min, const int max)
		{
			if (game::Dvar_FindVar(name) == nullptr)
			{
				game::Dvar_RegisterInt(game::generateHashValue(name), name, value, min, max,
					game::DVAR_FLAG_NONE);
				console::info("[gamemodes] registered %s = %i\n", name, value);
				return;
			}

			const auto text = std::to_string(value);
			game::Dvar_SetFromStringByNameFromSource(name, text.data(), game::DVAR_SOURCE_INTERNAL);
		}

		void set_rule_float(const char* name, const float value, const float min, const float max)
		{
			if (game::Dvar_FindVar(name) == nullptr)
			{
				game::Dvar_RegisterFloat(game::generateHashValue(name), name, value, min, max,
					game::DVAR_FLAG_NONE);
				console::info("[gamemodes] registered %s = %f\n", name, value);
				return;
			}

			const auto text = std::to_string(value);
			game::Dvar_SetFromStringByNameFromSource(name, text.data(), game::DVAR_SOURCE_INTERNAL);
		}

		void set_rule_bool(const char* name, const bool value)
		{
			if (game::Dvar_FindVar(name) == nullptr)
			{
				game::Dvar_RegisterBool(game::generateHashValue(name), name, value, game::DVAR_FLAG_NONE);
				console::info("[gamemodes] registered %s = %i\n", name, value ? 1 : 0);
				return;
			}

			game::Dvar_SetFromStringByNameFromSource(name, value ? "1" : "0", game::DVAR_SOURCE_INTERNAL);
		}

		// string rule dvar (scr_<gametype>_maxagents is a string the exe parses with atoi; an int
		// dvar would be read as a char pointer). Only called from the main pipeline: string dvars
		// cannot be registered in post_unpack (AGENTS.md).
		void set_rule_string(const char* name, const char* value)
		{
			if (game::Dvar_FindVar(name) == nullptr)
			{
				game::Dvar_RegisterString(game::generateHashValue(name), name, value, game::DVAR_FLAG_NONE);
				console::info("[gamemodes] registered %s = %s\n", name, value);
				return;
			}

			game::Dvar_SetFromStringByNameFromSource(name, value, game::DVAR_SOURCE_INTERNAL);
		}

		// B1: the party modes change global (non scr_<ref>_) rule dvars that the stock engine
		// registered once, e.g. scr_player_healthregen, scr_game_hardpoints, scr_game_mmUavTime
		// and g_oldschool. Those keep their party value after the match, so the next normal match
		// had no health regen and no killstreaks. Remember the value the dvar had before the first
		// party mode touched it and restore it in reset_mode_dvars().
		std::map<std::string, std::string> saved_globals;

		// CLEAN-STATE G2 (14 Dec): the *_hashed dvar types (xblive_privatematch is one) keep their value
		// encoded; current.enabled/integer/value read the encoded bytes (the G2 trace showed
		// "privatematch" 0, 3, 13 ... 254). Dvar_ValueToString decodes them.
		bool is_hashed_type(const game::dvar_t* dvar)
		{
			return dvar->type == game::dvar_type::boolean_hashed || dvar->type == game::dvar_type::integer_hashed ||
				dvar->type == game::dvar_type::value_hashed;
		}

		std::string hashed_value_string(const game::dvar_t* dvar)
		{
			const auto* text = game::Dvar_ValueToString(const_cast<game::dvar_t*>(dvar), true, dvar->current);
			return text ? text : "";
		}

		std::string dvar_value_string(const game::dvar_t* dvar)
		{
			if (is_hashed_type(dvar))
			{
				return hashed_value_string(dvar);
			}

			switch (dvar->type)
			{
			case game::dvar_type::boolean:
				return dvar->current.enabled ? "1" : "0";
			case game::dvar_type::integer:
			case game::dvar_type::enumeration:
				return std::to_string(dvar->current.integer);
			case game::dvar_type::value:
				return std::to_string(dvar->current.value);
			default:
				return dvar->current.string ? dvar->current.string : "";
			}
		}

		void remember_global(const char* name, const char* fallback = nullptr)
		{
			if (saved_globals.contains(name))
			{
				return;
			}

			const auto* dvar = game::Dvar_FindVar(name);
			if (!dvar)
			{
				// the engine owns these normally; a party mode may create one that did not exist
				// before (scr_player_healthregen is created by the Prop Hunt GSC). Without a
				// fallback there is nothing to restore; with one, restore the normal value.
				if (fallback)
				{
					saved_globals[name] = fallback;
				}
				return;
			}

			saved_globals[name] = dvar_value_string(dvar);
		}

		void restore_globals()
		{
			for (const auto& [name, value] : saved_globals)
			{
				game::Dvar_SetFromStringByNameFromSource(name.data(), value.data(), game::DVAR_SOURCE_INTERNAL);
			}

			saved_globals.clear();
		}

		// maps/mp/gametypes/_hodgepodge_ph.gsc setupdvars(), with the mode's own dvar prefix.
		// B2: the map-specific branch (mp_shipment: timelimit 2.2, g_oldschool 1) is done in GSC
		// (ph_setupdvars_stub uses getmapname()); on_map() in the g_gametype callback still sees
		// the PREVIOUS map.
		void apply_prop_hunt_dvars(const bool madprops)
		{
			const auto prefix = std::string("scr_") + (madprops ? "mprops" : "ph") + "_";

			remember_global("scr_game_hardpoints");
			set_rule_int("scr_game_hardpoints", 0, 0, 10);
			set_rule_float((prefix + "timelimit").data(), 4.0f, 0.0f, 60.0f);
			set_rule_int((prefix + "scorelimit").data(), 0, 0, 10000);
			set_rule_int((prefix + "roundlimit").data(), 4, 0, 20);
			set_rule_int((prefix + "winlimit").data(), 3, 0, 20);
			set_rule_int((prefix + "numlives").data(), madprops ? 4 : 1, 0, 20);
			set_rule_int((prefix + "roundswitch").data(), 1, 0, 9);
			set_rule_int((prefix + "halftime").data(), 0, 0, 1);

			// the H1 script only does this for the non-madprops round
			if (!madprops)
			{
				// not registered in a normal match; the normal value is regen on (the dvar is
				// only created by the Prop Hunt GSC, so the pre-ph state is "absent" = on)
				remember_global("scr_player_healthregen", "1");
				set_rule_int("scr_player_healthregen", 0, 0, 100);
			}

			// a later party mode must not inherit the oldschool rule from the previous one; the GSC
			// stub switches it back on for mp_shipment
			remember_global("g_oldschool");
			set_rule_bool("g_oldschool", false);
		}

		// maps/mp/gametypes/_hodgepodge.gsc setupdvarsmm()
		void apply_slasher_dvars()
		{
			remember_global("scr_game_hardpoints");
			set_rule_int("scr_game_hardpoints", 0, 0, 10);
			set_rule_float("scr_slasher_timelimit", 10.0f, 0.0f, 60.0f);
			set_rule_int("scr_slasher_numlives", 1, 0, 20);
			remember_global("scr_game_mmUavTime");
			set_rule_float("scr_game_mmUavTime", 30.0f, 0.0f, 600.0f);
			remember_global("g_oldschool");
			set_rule_bool("g_oldschool", true);
		}

		// maps/mp/gametypes/_hodgepodge.gsc setupdvarsrpg(): no limits, but g_oldschool has to be
		// in place before the map load too (_gamelogic::init reads it)
		void apply_rpg_dvars()
		{
			remember_global("g_oldschool");
			set_rule_bool("g_oldschool", true);
		}

		void reset_mode_dvars()
		{
			const auto* previous = game::Dvar_FindVar("mwx_gamemode");
			const auto had_mode = previous && previous->current.string && *previous->current.string;

			game::Dvar_SetFromStringByNameFromSource("scr_game_hodgepodgeMode", "0", game::DVAR_SOURCE_INTERNAL);
			game::Dvar_SetFromStringByNameFromSource("scr_game_madprops", "0", game::DVAR_SOURCE_INTERNAL);
			game::Dvar_SetFromStringByNameFromSource("mwx_gamemode", "", game::DVAR_SOURCE_INTERNAL);

			// the global rule dvars a party mode changed go back to the value the normal game had
			// before the party mode (B1). restore also when the mode flag is already empty, so a
			// leaked value from an earlier match is cleaned up on the next normal gametype.
			if (had_mode || !saved_globals.empty())
			{
				restore_globals();
			}
		}
	}

	void apply_gametype(const char* gametype)
	{
		if (!gametype)
		{
			return;
		}

		const auto* mode = find(gametype);
		if (mode)
		{
			game::Dvar_SetFromStringByNameFromSource("scr_game_hodgepodgeMode",
				std::to_string(mode->hodgepodge).data(), game::DVAR_SOURCE_INTERNAL);
			game::Dvar_SetFromStringByNameFromSource("scr_game_madprops",
				std::to_string(mode->madprops).data(), game::DVAR_SOURCE_INTERNAL);
			game::Dvar_SetFromStringByNameFromSource("mwx_gamemode", mode->ref, game::DVAR_SOURCE_INTERNAL);

			if (std::strcmp(mode->ref, "ph") == 0)
			{
				apply_prop_hunt_dvars(false);
			}
			else if (std::strcmp(mode->ref, "mprops") == 0)
			{
				apply_prop_hunt_dvars(true);
			}
			else if (std::strcmp(mode->ref, "slasher") == 0)
			{
				apply_slasher_dvars();
			}
			else if (std::strcmp(mode->ref, "rpg") == 0)
			{
				apply_rpg_dvars();
			}

			return;
		}

		// normal gametype: a later match must not inherit a party mode's dvars
		reset_mode_dvars();

		// Survival (November fault 1): the agent slots are allocated from scr_<gametype>_maxagents,
		// which the engine reads as a STRING before the map load and caps at 24. Without it
		// getmaxagents() is 0 and add_humanoid_agent() returns undefined for every enemy.
		if (std::strcmp(gametype, "survival") == 0)
		{
			set_rule_string("scr_survival_maxagents", "24");
			console::info("[gamemodes] survival: scr_survival_maxagents = 24 (agent slots)\n");
		}
	}

	namespace
	{
		bool debug_enabled()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_debug_gamemodes");
			return dvar && dvar->current.enabled;
		}

		utils::hook::detour ui_get_game_type_display_name_hook;

		const mode* active_mode_for(const char* base)
		{
			const auto* dvar = game::Dvar_FindVar("mwx_gamemode");
			const auto* value = dvar && dvar->current.string ? dvar->current.string : nullptr;
			if (!value || !*value)
			{
				return nullptr;
			}

			const auto* mode = find(value);
			if (mode && std::strcmp(mode->base, base) == 0)
			{
				return mode;
			}

			return nullptr;
		}

		// QUEUE-19 N11/N22 (REPLY-Q19-6): the loading screen and two other draw paths do not call
		// UI_GetGameTypeDisplayName; they translate the gametype table entry at the index of an int
		// dvar. The table is at game+0xA9C29C0: int count at +4, entries from +8, stride 0x6C,
		// ref char[12] at +0, name key char[32] at +0x0C, desc key char[32] at +0x2C. While a party
		// mode is active, write the mode's MWX_GAMETYPE_* keys into its base entry ("war") and
		// restore the saved keys once no party mode is active.
		constexpr std::uintptr_t gametype_table_rva = 0xA9C29C0;

		struct gametype_entry
		{
			char ref[12];
			char name[32];
			char desc[32];
			std::uint8_t rest[0x6C - 0x4C];
		};
		static_assert(sizeof(gametype_entry) == 0x6C, "gametype table stride");

		struct saved_keys
		{
			bool saved = false;
			char name[32]{};
			char desc[32]{};
		};

		std::mutex loading_screen_mutex;
		std::map<std::string, saved_keys> saved_keys_by_base;
		std::string patched_base;
		bool table_checked = false;

		gametype_entry* gametype_table_entry(const char* ref, int* out_count = nullptr)
		{
			if (!game::base_address)
			{
				return nullptr;
			}

			const auto table = reinterpret_cast<std::uint8_t*>(game::base_address + gametype_table_rva);
			const auto count = *reinterpret_cast<int*>(table + 4);
			if (out_count) { *out_count = count; }
			if (count < 10 || count > 64)
			{
				return nullptr;
			}

			auto* entries = reinterpret_cast<gametype_entry*>(table + 8);
			for (auto i = 0; i < count; ++i)
			{
				if (std::strncmp(entries[i].ref, ref, sizeof(entries[i].ref)) == 0)
				{
					return &entries[i];
				}
			}
			return nullptr;
		}

		const mode* active_party_mode()
		{
			for (const auto* dvar_name : {"mwx_gamemode", "ui_gametype"})
			{
				const auto* dvar = game::Dvar_FindVar(dvar_name);
				const auto* value = dvar && dvar->current.string ? dvar->current.string : nullptr;
				if (value && *value)
				{
					if (const auto* mode = find(value))
					{
						return mode;
					}
				}
			}
			return nullptr;
		}

		void write_key(char (&target)[32], const char* key)
		{
			std::memset(target, 0, sizeof(target));
			if (key)
			{
				std::strncpy(target, key, sizeof(target) - 1);
			}
		}

		void apply_loading_screen_name()
		{
			std::lock_guard<std::mutex> lock(loading_screen_mutex);

			int count = 0;
			auto* war = gametype_table_entry("war", &count);
			if (!table_checked)
			{
				table_checked = true;
				if (war)
				{
					console::info("[gamemodes] gametype table check: %i entries, 'war' at game+0x%llX\n",
						count, static_cast<unsigned long long>(gametype_table_rva));
				}
				else
				{
					console::warn("[gamemodes] gametype table check failed (%i entries, no 'war') - "
						"loading screen name unchanged\n", count);
				}
			}
			if (!war)
			{
				return;
			}

			const auto* mode = active_party_mode();
			const std::string base = mode && mode->base ? mode->base : "";

			// QUEUE-19 6b: every party mode patches the entry of its own base (war, dm, koth, dom,
			// sd). Restore all saved entries when the active base changes or no party mode runs.
			if (base != patched_base)
			{
				for (const auto& [ref, keys] : saved_keys_by_base)
				{
					if (auto* saved_entry = gametype_table_entry(ref.c_str()))
					{
						std::memcpy(saved_entry->name, keys.name, sizeof(saved_entry->name));
						std::memcpy(saved_entry->desc, keys.desc, sizeof(saved_entry->desc));
					}
				}
				if (!saved_keys_by_base.empty() && debug_enabled())
				{
					console::info("[gamemodes] loading screen names restored (%i base(s))\n",
						static_cast<int>(saved_keys_by_base.size()));
				}
				saved_keys_by_base.clear();
				patched_base = base;
			}

			if (!mode || base.empty())
			{
				return;
			}

			auto* entry = gametype_table_entry(base.c_str());
			if (!entry)
			{
				if (debug_enabled())
				{
					console::warn("[gamemodes] no gametype table entry for base '%s'\n", base.c_str());
				}
				return;
			}

			auto& keys = saved_keys_by_base[base];
			if (!keys.saved)
			{
				std::memcpy(keys.name, entry->name, sizeof(entry->name));
				std::memcpy(keys.desc, entry->desc, sizeof(entry->desc));
				keys.saved = true;
			}
			write_key(entry->name, mode->name);
			write_key(entry->desc, mode->desc);
			if (debug_enabled())
			{
				console::info("[gamemodes] loading screen name <- %s (base %s)\n", mode->name, base.c_str());
			}
		}

		const char* ui_get_game_type_display_name_stub(const char* gametype)
		{
			if (debug_enabled())
			{
				console::info("[gamemodes] display name for '%s'\n", gametype ? gametype : "");
			}

			if (gametype)
			{
				if (const auto* mode = find(gametype))
				{
					return game::UI_SafeTranslateString(mode->name);
				}

				if (const auto* mode = active_mode_for(gametype))
				{
					return game::UI_SafeTranslateString(mode->name);
				}
			}

			return ui_get_game_type_display_name_hook.invoke<const char*>(gametype);
		}

		utils::hook::detour cbuf_add_text_hook;

		std::atomic_bool enforcing_ui_gametype{false};

		// M4b: the game setup restore writes the engine's match-rules gametype ("war") back into
		// ui_gametype after the pick. Keep the picked ref while a private match is being set up;
		// the start path and the loadscreen read ui_gametype.
		// CLEAN-STATE G2/X10 (14 Dec): the Party "second start" ran the previous base mode (ph -> mugger)
		// although the smoke never reopens the chooser between the two starts. Trace every ui_gametype
		// change with the pick and xblive_privatematch (mwx_debug_gamemodes, set by menu-smoke).
		// -1 = no such dvar
		int private_match_value()
		{
			const auto* dvar = game::Dvar_FindVar("xblive_privatematch");
			if (dvar == nullptr)
			{
				return -1;
			}

			if (is_hashed_type(dvar))
			{
				const auto text = hashed_value_string(dvar);
				return !text.empty() && text != "0" && text != "false" ? 1 : 0;
			}

			return dvar->current.enabled ? 1 : 0;
		}

		void trace_ui_gametype(const char* what, const char* value)
		{
			if (!debug_enabled())
			{
				return;
			}

			const auto* selected = game::Dvar_FindVar("mwx_selected_gametype");
			const auto* g_gametype = game::Dvar_FindVar("g_gametype");
			console::info("[gamemodes] %s '%s' (pick '%s', privatematch %d, g_gametype '%s')\n", what,
				value ? value : "<null>",
				selected && selected->current.string ? selected->current.string : "<none>",
				private_match_value(),
				g_gametype && g_gametype->current.string ? g_gametype->current.string : "<none>");
		}

		void on_ui_gametype(game::dvar_value* value)
		{
			trace_ui_gametype(enforcing_ui_gametype ? "ui_gametype (ours)" : "ui_gametype changed",
				value ? value->string : nullptr);
			if (enforcing_ui_gametype)
			{
				return;
			}

			const auto* selected = game::Dvar_FindVar("mwx_selected_gametype");
			if (selected == nullptr || selected->current.string == nullptr || *selected->current.string == '\0')
			{
				return;
			}

			if (private_match_value() != 1)
			{
				return;
			}

			const auto* current = value != nullptr && value->string != nullptr ? value->string : nullptr;
			if (current != nullptr && std::strcmp(current, selected->current.string) == 0)
			{
				return;
			}

			enforcing_ui_gametype = true;
			game::Dvar_SetFromStringByNameFromSource("ui_gametype", selected->current.string,
				game::DVAR_SOURCE_INTERNAL);
			enforcing_ui_gametype = false;
		}

		// Q20 part 5: the lobby's OPTIONS page follows ui_gametype. A party pick only reaches
		// mwx_selected_gametype (MatchRules.SetData refuses the party ref), so the page kept the
		// previous mode's recipe until the match started. Push the pick into ui_gametype right away,
		// with the same internal source the start path uses (the UI's own SetDvarString is ignored).
		void on_selected_gametype(game::dvar_value* value)
		{
			if (!value || !value->string || *value->string == '\0')
			{
				return;
			}

			const auto* ui = game::Dvar_FindVar("ui_gametype");
			if (ui != nullptr && ui->current.string != nullptr && std::strcmp(ui->current.string, value->string) == 0)
			{
				return;
			}

			if (debug_enabled())
			{
				console::info("[gamemodes] ui_gametype <- %s (mode pick)\n", value->string);
			}

			enforcing_ui_gametype = true;
			game::Dvar_SetFromStringByNameFromSource("ui_gametype", value->string, game::DVAR_SOURCE_INTERNAL);
			enforcing_ui_gametype = false;
		}

		// M4b: the private match start (xpartygo) reads ui_gametype, but the game setup restore writes
		// the engine's match-rules gametype ("war") back into it. Re-apply the gametype picked in the
		// menu right before the start command runs.
		void cbuf_add_text_stub(const int local_client_num, const int controller, const char* text)
		{
			// QUEUE-19 N11: right before a map/connect command, so the loadscreen entry is right.
			apply_loading_screen_name();

			if (text != nullptr && (std::strstr(text, "party") || std::strstr(text, "map ") ||
				std::strstr(text, "devmap") || std::strstr(text, "launch")))
			{
				trace_ui_gametype("cbuf", text);
			}

			if (text != nullptr && std::strstr(text, "xpartygo") != nullptr)
			{
				const auto* selected = game::Dvar_FindVar("mwx_selected_gametype");
				if (selected != nullptr && selected->current.string != nullptr && *selected->current.string != '\0')
				{
					enforcing_ui_gametype = true;
					game::Dvar_SetFromStringByNameFromSource("ui_gametype", selected->current.string,
						game::DVAR_SOURCE_INTERNAL);
					enforcing_ui_gametype = false;
				}
			}

			cbuf_add_text_hook.invoke<void>(local_client_num, controller, text);
		}

		// is a gametype script of ours in the loaded zones?
		bool mode_script_exists(const char* ref)
		{
			const std::string script = std::string("maps/mp/gametypes/") + ref;

			if (game::DB_XAssetExists(game::ASSET_TYPE_SCRIPTFILE, script.data()) != 0)
			{
				return true;
			}

			// LANE 2 (MODES, 24 Dec 20:47): on the command line (+set g_gametype survival +map ...)
			// the zones are not loaded yet, so DB_XAssetExists says no for a script that is deployed
			// and fine - the survival start was rewritten to war every time. The deployed rawfile is
			// the answer until the zones are in.
			return utils::io::file_exists("mwx/" + script + ".gsc");
		}

		void install_survival_lua_when_running();

		void on_g_gametype(game::dvar_value* value)
		{			if (!value || !value->string)
			{
				return;
			}

			if (debug_enabled())
			{
				console::info("[gamemodes] g_gametype <- %s\n", value->string);
			}

			// ERA-CONTRACT E5b (MODES): a hidden mode cannot be started, not even by a dvar or a
			// server config - the match falls back to Team Deathmatch and says why
			if (is_hidden(value->string))
			{
				console::warn("[gamemodes] '%s' is hidden in this era, starting war instead\n", value->string);
				game::Dvar_SetFromStringByNameFromSource("g_gametype", "war", game::DVAR_SOURCE_INTERNAL);
				return;
			}

			// a gametype of ours whose script is not in the loaded zones never comes up: the level is
			// never created and the server keeps running frames for the connected client (survival
			// crash 0x1404203C2: g_clients[].field_48A0 NULL). That is what a client and a data\mwx
			// from different builds looks like. Refuse the start and say why instead of crashing.
			if (std::strcmp(value->string, "survival") == 0 && !mode_script_exists(value->string))
			{
				console::error("[gamemodes] survival has no script in the loaded zones "
					"(maps/mp/gametypes/survival.gsc): mwx.exe and data\\mwx are from different builds. "
					"Starting war instead.\n");
				game::Dvar_SetFromStringByNameFromSource("g_gametype", "war", game::DVAR_SOURCE_INTERNAL);
				return;
			}

			apply_gametype(value->string);

			// the survival HUD/shop install as soon as the mode writes its HUD dvar: the gametype is
			// applied before the map load (SV_Loaded false), and with the agents backend no bot
			// request ever runs the install (MODES, lane 2: the HUD never appeared, the screenshot
			// showed the stock HUD). The watcher also covers a client that joins later.
			if (std::strcmp(value->string, "survival") == 0)
			{
				install_survival_lua_when_running();
			}
		}

		// The HUD and the shop watcher sit on the LUI roots; the install is a no-op for a root that has
		// them. Runs once a second while a survival match writes its HUD dvar, and clears that dvar in
		// the menu so nothing of the last match is left on screen.
		void run_survival_lua_install()
		{
			const auto* hud = game::Dvar_FindVar("mwx_surv_hud");
			if (!hud || !hud->current.string || !*hud->current.string)
			{
				return;
			}

			if (game::VirtualLobby_Loaded())
			{
				for (const auto* name : {"mwx_surv_hud", "mwx_surv_money_0", "mwx_surv_money_1", "mwx_shop_open"})
				{
					game::Dvar_SetFromStringByNameFromSource(name, "", game::DVAR_SOURCE_INTERNAL);
				}
				return;
			}

			if (!ui_scripting::lui_running())
			{
				return;
			}

			std::string error;
			ui_scripting::eval(
				"if MWXSurvivalHud_Install then MWXSurvivalHud_Install() end; "
				"if MWXSurvivalShop_Install then MWXSurvivalShop_Install() end", nullptr, &error);

			static std::string last = "-";
			if (error != last)
			{
				last = error;
				console::info("[survival] HUD/shop Lua: %s\n", error.empty() ? "installed" : error.c_str());
			}
		}

		void install_survival_lua_when_running()
		{
			static std::atomic_bool watching{false};
			if (!watching.exchange(true))
			{
				scheduler::loop(run_survival_lua_install, scheduler::pipeline::main, 1s);
			}
		}

		// ERA-CONTRACT E5b (MODES): a hidden mode leaves the whitelist and the table, so the next
		// lookup rebuilds them without it
		void on_hidden_modes(game::dvar_value* value)
		{
			if (debug_enabled())
			{
				console::info("[gamemodes] hidden modes <- '%s'\n",
					value && value->string ? value->string : "");
			}

			invalidate();
		}

		// ERA-CONTRACT E5b (MODES): which modes the current era hides, read from the era table
		// itself (data\mwx\eras.json + the modes fragment: eras.<era>.modes.<ref> = "hidden").
		// era hmw has no states at all -> nothing hidden.
		std::atomic_bool setting_hidden{false};

		// a mode that builds its weapon set from the era's own guns (ERA-SPLIT E5b: Gun Game ladder,
		// Sharpshooter rotation, Gunfight loadouts, Hunted crate pool)
		bool needs_era_guns(const std::string& mode)
		{
			// Gun Game is not one of them: it has a ladder per era (HMW's, MWR's own)
			return mode == "sharpshooter" || mode == "gunfight" || mode == "hunted";
		}

		bool era_has_guns(const nlohmann::json& data)
		{
			if (!data.contains("guns") || !data["guns"].is_object())
			{
				return false;
			}

			for (auto slot = data["guns"].begin(); slot != data["guns"].end(); ++slot)
			{
				if (!slot.value().is_object())
				{
					continue;
				}

				for (auto klass = slot.value().begin(); klass != slot.value().end(); ++klass)
				{
					if (klass.value().is_array() && !klass.value().empty())
					{
						return true;
					}
				}
			}

			return false;
		}

		std::string hidden_modes_from_era()
		{
			std::string list;

			if (!era::loaded())
			{
				return list;
			}

			const auto& data = era::data();
			if (!data.contains("modes") || !data["modes"].is_object())
			{
				return list;
			}

			for (auto it = data["modes"].begin(); it != data["modes"].end(); ++it)
			{
				if (!it.value().is_string() || it.value().get<std::string>() != "hidden")
				{
					continue;
				}

				if (!list.empty())
				{
					list.push_back(' ');
				}

				list += it.key();
			}

			// an era whose gun table is not filled yet (mwr.json is MWR's) must not offer a mode that
			// builds its weapon set from those guns: it would fall back to another era's guns. The
			// mode comes back by itself when the era data has guns.
			if (era::current() != era::hmw && !era_has_guns(data))
			{
				for (auto it = data["modes"].begin(); it != data["modes"].end(); ++it)
				{
					if (!needs_era_guns(it.key()))
					{
						continue;
					}

					if (list.find(it.key()) != std::string::npos)
					{
						continue;
					}

					if (!list.empty())
					{
						list.push_back(' ');
					}

					list += it.key();

					console::info("[gamemodes] %s: no guns in era %s yet - the mode is hidden\n",
						it.key().data(), era::current().data());
				}
			}

			return list;
		}

		void refresh_hidden_modes()
		{
			if (setting_hidden)
			setting_hidden = true;
			const auto list = hidden_modes_from_era();
			game::Dvar_SetFromStringByNameFromSource("mwx_hidden_modes", list.data(), game::DVAR_SOURCE_INTERNAL);
			setting_hidden = false;

			if (debug_enabled())
			{
				console::info("[gamemodes] era '%s' hides '%s'\n", era::current().data(), list.data());
			}
		}

		// Survival (v4): GSC cannot run console commands (executecommand is not a H1 function), so the
		// mode asks for a bot with mwx_surv_bots 1 and the client spawns it here - the same three
		// calls bots.cpp's spawnBot command makes (SV_AddBot, SV_SpawnTestClient, the team/class
		// notifies), one bot per request. The request can arrive during the load (the mode sets the
		// dvar from its first wave), so it waits for the server instead of being dropped.
		void spawn_survival_bot(const int left = 80)
		{
			if (!game::SV_Loaded() || game::VirtualLobby_Loaded())
			{
				if (left > 0 && !game::VirtualLobby_Loaded())
				{
					scheduler::once([left]
					{
						spawn_survival_bot(left - 1);
					}, scheduler::pipeline::server, 250ms);
					return;
				}

				console::info("[survival] no bot: sv_loaded %i, virtual_lobby %i\n",
					game::SV_Loaded() ? 1 : 0, game::VirtualLobby_Loaded() ? 1 : 0);
				return;
			}

			const auto max_clients = game::svs_numclients ? *game::svs_numclients : 0;
			const auto clients = party::get_client_count();

			if (clients >= max_clients)
			{
				console::info("[survival] no bot: clients %i/%i\n", clients, max_clients);
				return;
			}

			const auto name = utils::string::va("surv%d", utils::cryptography::random::get_integer() % 1000);
			const auto* bot_ent = game::SV_AddBot(name);
			if (!bot_ent)
			{
				console::info("[survival] SV_AddBot('%s') returned null, retrying\n", name);

				// the server was not ready: try again once
				scheduler::once([]()
				{
					spawn_survival_bot();
				}, scheduler::pipeline::server, 100ms);
				return;
			}

			game::SV_SpawnTestClient(&game::g_entities[bot_ent->s.number]);

			if (game::Com_GetCurrentCoDPlayMode() == game::CODPLAYMODE_CORE)
			{
				const game::scr_entref_t entref{static_cast<uint16_t>(bot_ent->s.number), 0};
				scheduler::once([entref]
				{
					scripting::notify(entref, "luinotifyserver", {"team_select", 2});
					scheduler::once([entref]
					{
						auto* _class = utils::string::va("class%d", utils::cryptography::random::get_integer() % 5);
						scripting::notify(entref, "luinotifyserver", {"class_select", _class});
					}, scheduler::pipeline::server, 2s);
				}, scheduler::pipeline::server, 2s);
			}
		}

		void on_surv_bots(game::dvar_value* value)
		{
			if (!value || !value->string || std::strcmp(value->string, "1") != 0)
			{
				return;
			}

			game::Dvar_SetFromStringByNameFromSource("mwx_surv_bots", "0", game::DVAR_SOURCE_INTERNAL);
			scheduler::once([]()
			{
				spawn_survival_bot();
			}, scheduler::pipeline::server);
		}
	}

	game::RawFile* patch_rawfile(game::RawFile* original)
	{
		if (!original || !original->name || std::strcmp(original->name, gametype_list) != 0)
		{
			return original;
		}

		std::lock_guard<std::mutex> lock(cache_mutex);
		if (cached_rawfile_original != original)
		{
			cached_rawfile = build_rawfile(original);
			cached_rawfile_original = original;
		}

		return cached_rawfile ? cached_rawfile : original;
	}

	game::StringTable* patch_stringtable(game::StringTable* original)
	{
		if (!original || !original->name || !equals_ignore_case(original->name, gametype_table))
		{
			return original;
		}

		std::lock_guard<std::mutex> lock(cache_mutex);
		if (cached_table.original != original)
		{
			cached_table = {};
			cached_table.original = original;
		}
		if (cached_table.done)
		{
			return cached_table.result ? cached_table.result : original;
		}

		// built once per table (nullptr = nothing to add or not possible)
		cached_table.result = build_stringtable(original);
		cached_table.done = true;
		return cached_table.result ? cached_table.result : original;
	}

	void invalidate()
	{
		std::lock_guard<std::mutex> lock(cache_mutex);
		cached_rawfile_original = nullptr;
		cached_rawfile = nullptr;
		cached_table = {};
		console::info("[gamemodes] gametype table and whitelist cache cleared\n");
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			localized_strings::override("MWX_GAMETYPE_PH", "Prop Hunt");
			localized_strings::override("MWX_GAMETYPE_PH_DESC",
				"One team hides as props, the other hunts them. Survive the round as a prop or find them all.");
			localized_strings::override("MWX_GAMETYPE_MPROPS", "Mad Props");
			localized_strings::override("MWX_GAMETYPE_MPROPS_DESC",
				"Props hunt the soldiers. Props win by eliminating every soldier.");
			localized_strings::override("MWX_GAMETYPE_SLASHER", "Slasher");
			localized_strings::override("MWX_GAMETYPE_SLASHER_DESC",
				"One player is the Slasher with a shovel and a pistol. Survive until time runs out or take the Slasher down.");
			localized_strings::override("MWX_GAMETYPE_RPG", "RPGs Only");
			localized_strings::override("MWX_GAMETYPE_RPG_DESC", "Team Deathmatch with RPGs only.");
			localized_strings::override("MWX_GAMETYPE_OIC", "One in the Chamber");
			localized_strings::override("MWX_GAMETYPE_OIC_DESC",
				"Free-for-all with a single revolver round. Every kill gives one more round. Three lives.");
			localized_strings::override("MWX_GAMETYPE_AON", "All or Nothing");
			localized_strings::override("MWX_GAMETYPE_AON_DESC",
				"Free-for-all with an empty pistol, a throwing knife and Scavenger. 20 kills, 10 minutes.");
			localized_strings::override("MWX_GAMETYPE_CRANKED", "Cranked");
			localized_strings::override("MWX_GAMETYPE_CRANKED_DESC",
				"Team Deathmatch. A kill starts a 30 second fuse; keep killing to reset it, or explode.");
			localized_strings::override("MWX_GAMETYPE_SHRP", "Sharpshooter");
			localized_strings::override("MWX_GAMETYPE_SHRP_DESC",
				"Team Deathmatch. Everyone carries the same weapon, rotating every 45 seconds. Killstreak perks at 5, 10 and 15 kills.");
			localized_strings::override("MWX_GAMETYPE_REINFORCE", "Reinforce");
			localized_strings::override("MWX_GAMETYPE_REINFORCE_DESC",
				"Rounds with one life. Capture the point to bring your dead teammates back, or eliminate the enemy team.");
			localized_strings::override("MWX_GAMETYPE_SRESCUE", "Search & Rescue");
			localized_strings::override("MWX_GAMETYPE_SRESCUE_DESC",
				"Search & Destroy with tags. A dead player drops a tag; a teammate can revive them, an enemy confirms the kill.");
			localized_strings::override("MWX_GAMETYPE_MUGGER", "Mugger");
			localized_strings::override("MWX_GAMETYPE_MUGGER_DESC",
				"Free-for-all. Kills drop tags, grab them to bank them. Melee kills steal the victim's tags.");
			localized_strings::override("MWX_GAMETYPE_ARENA", "Arena");
			localized_strings::override("MWX_GAMETYPE_ARENA_DESC",
				"Rounds with one life. A neutral flag appears late in the round or when a team is down to one; capture it to win.");
			localized_strings::override("MWX_GAMETYPE_SAS", "Sticks and Stones");
			localized_strings::override("MWX_GAMETYPE_SAS_DESC",
				"Free-for-all with the crossbow, a knife and a throwing knife. A throwing knife kill or a suicide bankrupts the victim.");
			localized_strings::override("MWX_GAMETYPE_SAS_CAPS", "STICKS AND STONES");
			localized_strings::override("SAS", "STICKS AND STONES");
			// SAS objectives are in stock_objectives (both cases).
			localized_strings::override("MWX_SAS_BANKRUPTED", "BANKRUPTED!");
			localized_strings::override("MWX_SAS_BANKRUPT_ENEMY", "BANKRUPTED AN ENEMY!");
			localized_strings::override("MWX_PARTY_CAPS", "PARTY");

			// PARALLEL-3: Gunfight / Gridiron / Hunted
			localized_strings::override("MWX_GAMETYPE_GUNFIGHT", "Gunfight");
			localized_strings::override("MWX_GAMETYPE_GUNFIGHT_DESC",
				"2v2, rounds with one life. All four players share one random loadout, new every 2 rounds. Overtime flag when the clock runs out.");
			localized_strings::override("MWX_GAMETYPE_GRIDIRON", "Gridiron");
			localized_strings::override("MWX_GAMETYPE_GRIDIRON_DESC",
				"One ball, two goals. Carry it in for 7, throw it in for 3. The carrier cannot shoot. 50 points, 10 minutes.");
			localized_strings::override("MWX_GAMETYPE_HUNTED", "Hunted");
			localized_strings::override("MWX_GAMETYPE_HUNTED_DESC",
				"A pistol with one magazine and a knife. Weapons come from timed drops, one magazine each. First team to 65 kills.");
			localized_strings::override("MWX_GAMETYPE_GUNFIGHT_CAPS", "GUNFIGHT");
			localized_strings::override("MWX_GAMETYPE_GRIDIRON_CAPS", "GRIDIRON");
			localized_strings::override("MWX_GAMETYPE_HUNTED_CAPS", "HUNTED");
			localized_strings::override("MWX_GAMETYPE_SURVIVAL", "Survival");
			localized_strings::override("MWX_GAMETYPE_SURVIVAL_DESC",
				"Waves of enemies, money per kill, a break between waves. Prototype: mwx_survival 1.");
			localized_strings::override("MWX_GAMETYPE_SURVIVAL_CAPS", "SURVIVAL");
			localized_strings::override("SURVIVAL", "SURVIVAL");
			// survival: stations, shop, last stand
			localized_strings::override("MWX_SURV_STATION_WEAPONS", "Weapons");
			localized_strings::override("MWX_SURV_STATION_EQUIPMENT", "Equipment");
			localized_strings::override("MWX_SURV_STATION_SUPPORT", "Support");
			localized_strings::override("MWX_SURV_STATION_LOCKED", "This station opens in a later wave.");
			localized_strings::override("MWX_SURV_SHOP_OPEN", "Choose what to buy.");
			localized_strings::override("MWX_SURV_SHOP_EMPTY", "Nothing for sale here yet.");
			localized_strings::override("MWX_SURV_SHOP_NOMONEY", "Not enough money.");
			localized_strings::override("MWX_SURV_SHOP_BOUGHT", "Bought.");
			localized_strings::override("MWX_SURV_SHOP_HAVE", "You already have this.");
			localized_strings::override("MWX_SURV_SHARE_SENT", "You shared $500 with your partner.");
			localized_strings::override("MWX_SURV_SHARE_RECEIVED", "Your partner shared credits with you.");
			localized_strings::override("MWX_SURV_ARMOR", "Armour: 100 points.");
			localized_strings::override("MWX_SURV_REVIVED", "You revived your partner.");
			localized_strings::override("MWX_SURV_REVIVED_SELF", "Your partner revived you.");
			localized_strings::override("MWX_SURV_USE", "Use the station");
			localized_strings::override("MWX_SURV_REVIVE", "Revive your partner");
			// the HUD's own phrases (the reference's SO_SURVIVAL_* strings, our keys)
			localized_strings::override("MWX_SURV_WAVE_TITLE", "WAVE");
			localized_strings::override("MWX_SURV_ENEMIES_LEFT", "ENEMIES LEFT");
			localized_strings::override("MWX_SURV_ENEMY_LEFT", "1 ENEMY LEFT");
			localized_strings::override("MWX_SURV_NEXT_WAVE", "NEXT WAVE IN");
			localized_strings::override("MWX_SURV_GET_READY", "GET READY");
			localized_strings::override("MWX_SURV_CLEARED", "CLEARED");
			localized_strings::override("MWX_SURV_OVER", "SURVIVAL OVER");
			localized_strings::override("MWX_SURV_ARMOUR", "ARMOUR");
			localized_strings::override("MWX_SURV_PARTNER_DOWN", "PARTNER DOWN - REVIVE");
			localized_strings::override("MWX_SURV_CHOPPER_DOWN", "Chopper destroyed: $250");
			localized_strings::override("MWX_SURV_WAVE", "Survive the wave.");
			localized_strings::override("GUNFIGHT", "GUNFIGHT");
			localized_strings::override("GRIDIRON", "GRIDIRON");
			localized_strings::override("HUNTED", "HUNTED");
			localized_strings::override("MWX_GUNFIGHT_OT", "OVERTIME");
			localized_strings::override("MWX_GUNFIGHT_OT_FLAG", "OVERTIME FLAG SPAWNED - CAPTURE IT");
			localized_strings::override("MWX_GRIDIRON_BALL", "BALL");
			localized_strings::override("MWX_GRIDIRON_BALL_LOOSE", "BALL LOOSE");
			localized_strings::override("MWX_GRIDIRON_HAS_BALL", "HAS THE BALL");
			localized_strings::override("MWX_GRIDIRON_PASS", "PASS");
			localized_strings::override("MWX_GRIDIRON_SCORE", "SCORE!");
			localized_strings::override("MWX_GRIDIRON_BALL_DROPPED", "BALL DROPPED");
			localized_strings::override("MWX_GRIDIRON_BALL_RESET", "BALL RESET");
			localized_strings::override("MWX_GRIDIRON_THROW_HINT", "MELEE TO THROW - AIM AT A TEAMMATE TO PASS");
			localized_strings::override("MWX_HUNTED_DROP", "WEAPON DROP INCOMING");
			localized_strings::override("MWX_HUNTED_NEXT_DROP", "NEXT DROP");
			localized_strings::override("MWX_GUNFIGHT_BIGMAP",
				"GUNFIGHT: THIS MAP IS LARGER THAN THE GUNFIGHT ARENAS - SEE THE SMALL MAP LIST");

			// real extra gametypes: Infected (our port), Drop Zone (HMW's dz.gsc)
			localized_strings::override("MPUI_INFECT", "Infected");
			localized_strings::override("MPUI_INFECT_CAPS", "INFECTED");
			localized_strings::override("INFECT", "INFECTED");
			// Infected objectives are in stock_objectives (both cases).
			localized_strings::override("MPUI_DZ", "Drop Zone");
			localized_strings::override("MPUI_DZ_CAPS", "DROP ZONE");
			localized_strings::override("DZ", "DROP ZONE");
			localized_strings::override("MWX_GAMETYPE_DZ_DESC", "Capture the drop zone to earn points and care packages.");

			// caps names in the setup/pre-match menus
			localized_strings::override("MWX_GAMETYPE_PH_CAPS", "PROP HUNT");
			localized_strings::override("MWX_GAMETYPE_MPROPS_CAPS", "MAD PROPS");
			localized_strings::override("MWX_GAMETYPE_SLASHER_CAPS", "SLASHER");
			localized_strings::override("MWX_GAMETYPE_RPG_CAPS", "RPGS ONLY");
			localized_strings::override("MWX_GAMETYPE_OIC_CAPS", "ONE IN THE CHAMBER");
			localized_strings::override("MWX_GAMETYPE_AON_CAPS", "ALL OR NOTHING");
			localized_strings::override("MWX_GAMETYPE_CRANKED_CAPS", "CRANKED");
			localized_strings::override("MWX_GAMETYPE_SHRP_CAPS", "SHARPSHOOTER");
			localized_strings::override("MWX_GAMETYPE_REINFORCE_CAPS", "REINFORCE");
			localized_strings::override("MWX_GAMETYPE_SRESCUE_CAPS", "SEARCH & RESCUE");
			localized_strings::override("MWX_GAMETYPE_MUGGER_CAPS", "MUGGER");
			localized_strings::override("MWX_GAMETYPE_ARENA_CAPS", "ARENA");

			// loadscreen names ("@" .. upper(ui_gametype))
			localized_strings::override("PH", "PROP HUNT");
			localized_strings::override("MPROPS", "MAD PROPS");
			localized_strings::override("SLASHER", "SLASHER");
			localized_strings::override("RPG", "RPGS ONLY");
			localized_strings::override("OIC", "ONE IN THE CHAMBER");
			localized_strings::override("AON", "ALL OR NOTHING");
			localized_strings::override("CRANKED", "CRANKED");
			localized_strings::override("SHARPSHOOTER", "SHARPSHOOTER");
			localized_strings::override("REINFORCE", "REINFORCE");
			localized_strings::override("SRESCUE", "SEARCH & RESCUE");
			localized_strings::override("MUGGER", "MUGGER");
			localized_strings::override("ARENA", "ARENA");

			// HUD and splash strings of the One in the Chamber / All or Nothing / Cranked scripts
			localized_strings::override("MWX_OIC_LIVES_3", "LIVES: 3");
			localized_strings::override("MWX_OIC_LIVES_2", "LIVES: 2");
			localized_strings::override("MWX_OIC_LIVES_1", "LIVES: 1");
			localized_strings::override("MWX_OIC_LIVES_0", "LIVES: 0");
			localized_strings::override("MWX_AON_ONE_KILL", "1 KILL LEFT");
			localized_strings::override("MWX_AON_BONUS", "ALL OR NOTHING!");
			localized_strings::override("MWX_CRANKED", "CRANKED!");
			localized_strings::override("MWX_SHRP_WEAPON", "WEAPON");
			localized_strings::override("MWX_ARENA_FLAG_SPAWNED", "ARENA FLAG SPAWNED");

			// objective strings: the UI builds OBJECTIVES_<ref>(_SCORE|_HINT) with the ref as it is
			for (const auto& objective : objectives)
			{
				std::string upper = objective.ref;
				std::transform(upper.begin(), upper.end(), upper.begin(),
					[](const unsigned char c) { return static_cast<char>(std::toupper(c)); });

				for (const auto& ref : {std::string(objective.ref), upper})
				{
					localized_strings::override("OBJECTIVES_" + ref + "_SCORE", objective.text);
					localized_strings::override("OBJECTIVES_" + ref, objective.text);
					localized_strings::override("OBJECTIVES_" + ref + "_HINT", objective.text);
				}
			}

			// item 6: the stock gametypes' objective strings, so the private-match screens do not
			// show the raw key before the gametype's localization zone is loaded
			for (const auto& objective : stock_objectives)
			{
				const std::string base = std::string("OBJECTIVES_") + objective.ref;
				override_both_cases(base, objective.text);
				override_both_cases(base + "_SCORE", objective.score);
				override_both_cases(base + "_HINT", objective.hint);
			}

			// M4: the party ref is the gametype; the mode dvars follow it (both on the server and on a
			// listen host/client, so a dedicated server with +set g_gametype slasher works too)
			dvars::callback::on_new_value("g_gametype", on_g_gametype);
			dvars::callback::on_new_value("ui_gametype", on_ui_gametype);
			// Q20 part 5: a party pick only lands in mwx_selected_gametype (MatchRules.SetData
			// refuses the party ref, so ui_gametype kept the previous mode). The lobby's OPTIONS
			// page follows ui_gametype, so it showed the previous mode's recipe until the match
			// started. Push the pick into ui_gametype as soon as it is made, like xpartygo does.
			dvars::callback::on_new_value("mwx_selected_gametype", on_selected_gametype);
			// ERA-CONTRACT E5b (MODES): the era's hidden modes leave the whitelist/table
			dvars::callback::on_new_value("mwx_hidden_modes", on_hidden_modes);
			// ERA-CONTRACT E5b (MODES): a real era switch recomputes the hidden list. era::set is
			// callable from any thread, so the dvar write goes to the main pipeline.
			era::on_change([](const std::string&)
			{
				scheduler::once([]()
				{
					refresh_hidden_modes();
				}, scheduler::pipeline::main);
			});
			scheduler::once([]()
			{
				// the hidden list has to exist before the gametype is looked at below (a command
				// line or a server config may name a mode the era hides)
				dvars::register_string("mwx_hidden_modes", "", game::DVAR_FLAG_NONE,
					"Gametype refs the current era hides, space separated (empty = era hmw, nothing hidden)");
				refresh_hidden_modes();

				// the command line (+set g_gametype ...) is applied before the callback exists
				const auto* gametype = game::Dvar_FindVar("g_gametype");
				if (gametype && gametype->current.string)
				{
					if (is_hidden(gametype->current.string))
					{
						console::warn("[gamemodes] '%s' is hidden in era '%s', starting war instead\n",
							gametype->current.string, era::current().data());
						game::Dvar_SetFromStringByNameFromSource("g_gametype", "war", game::DVAR_SOURCE_INTERNAL);
					}
					else
					{
						apply_gametype(gametype->current.string);
					}
				}
			}, scheduler::pipeline::main);

			ui_get_game_type_display_name_hook.create(game::UI_GetGameTypeDisplayName,
				ui_get_game_type_display_name_stub);

			cbuf_add_text_hook.create(game::Cbuf_AddText, cbuf_add_text_stub);

			// QUEUE-19 N11/N22: keep the engine gametype table's "war" entry in step with the active
			// party mode (the loadscreen reads it directly), and restore it in the menu/next match.
			scheduler::once([]()
			{
				apply_loading_screen_name();
			}, scheduler::pipeline::main);
			scheduler::loop(apply_loading_screen_name, scheduler::pipeline::main,
				std::chrono::milliseconds(250));

			scheduler::once([]()
			{
				dvars::register_string("mwx_gamemode", "", game::DVAR_FLAG_NONE,
					"Current MWX party game mode (empty for normal modes)");
				dvars::register_string("mwx_selected_gametype", "", game::DVAR_FLAG_NONE,
					"Gametype picked in the private match game setup (applied when xpartygo starts)");
				dvars::register_bool("mwx_gsc_print", false, game::DVAR_FLAG_NONE, "Print GSC print()/println() output to the console (release builds)");
				dvars::register_bool("mwx_debug_gamemodes", false, game::DVAR_FLAG_NONE,
					"Log gamemode dvar writes and the loading screen menu");

				// survival prototype: the switch that offers the gametype and starts the mode, and
				// the enemy backend ("auto" = agents first with the bots as the fallback)
				dvars::register_string("mwx_survival", "1", game::DVAR_FLAG_NONE,
					"Survival prototype: 1 offers and starts the survival gametype");
				dvars::register_string("mwx_survival_backend", "auto", game::DVAR_FLAG_NONE,
					"Survival enemy backend: auto (agents, bots as fallback) | agents | bots");
				// the HUD and the shop talk to the Lua through these (string dvars: register in the
				// main pipeline, never in post_unpack - AGENTS.md)
				dvars::register_string("mwx_surv_hud", "", game::DVAR_FLAG_NONE,
					"Survival HUD: state|wave|total|enemies|timer|summary|elapsed");
				dvars::register_string("mwx_surv_money_0", "", game::DVAR_FLAG_NONE,
					"Survival money of split-screen player 1");
				dvars::register_string("mwx_surv_money_1", "", game::DVAR_FLAG_NONE,
					"Survival money of split-screen player 2");
				// per client (setclientdvar): the HUD root of that player reads its own copy
				dvars::register_string("mwx_surv_money", "", game::DVAR_FLAG_NONE,
					"Survival: this client's player money");
				dvars::register_string("mwx_surv_reward", "", game::DVAR_FLAG_NONE,
					"Survival: this client's last wave reward (the HUD splash)");
				dvars::register_string("mwx_surv_armor", "", game::DVAR_FLAG_NONE,
					"Survival: this client's armour points (0 = none)");
				dvars::register_string("mwx_surv_partnerdown", "", game::DVAR_FLAG_NONE,
					"Survival: 1 while the partner is down (the HUD prompt)");
				dvars::register_string("mwx_shop_open", "", game::DVAR_FLAG_NONE,
					"Survival shop: 1 while the popup is open");
				dvars::register_string("mwx_shop_open_client", "", game::DVAR_FLAG_NONE,
					"Survival shop: 1 on the client whose player opened the popup (two clients)");
				dvars::register_string("mwx_shop_title", "", game::DVAR_FLAG_NONE,
					"Survival shop: station name key");
				dvars::register_string("mwx_shop_items", "", game::DVAR_FLAG_NONE,
					"Survival shop: ref|price|kind;...");
				dvars::register_string("mwx_shop_money", "", game::DVAR_FLAG_NONE,
					"Survival shop: the buyer's money");
				dvars::register_string("mwx_shop_buy", "", game::DVAR_FLAG_NONE,
					"Survival shop: the ref the player picked");
				// DECISION-FACTIONS: the enemy army is the MAP's, so the army layer (the map -> two
				// armies table) names the hostile army's bodies/heads here; empty = the mode falls
				// back to the era role and says so once
				dvars::register_string("mwx_army_enemy_body", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy body (variant 1), empty = era role");
				dvars::register_string("mwx_army_enemy_head", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy head (variant 1)");
				dvars::register_string("mwx_army_enemy_body_2", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy body (variant 2)");
				dvars::register_string("mwx_army_enemy_head_2", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy head (variant 2)");
				dvars::register_string("mwx_army_enemy_body_3", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy body (variant 3)");
				dvars::register_string("mwx_army_enemy_head_3", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy head (variant 3)");
				dvars::register_string("mwx_army_enemy_body_4", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy body (variant 4)");
				dvars::register_string("mwx_army_enemy_head_4", "", game::DVAR_FLAG_NONE,
					"Survival: the map army's enemy head (variant 4)");
				dvars::register_bool("scr_survival_test", false, game::DVAR_FLAG_NONE,
					"Survival: 1 = a test drives the mode (no wave loop)");
				// the endless waves past 15 are slow to reach by hand: start there
				dvars::register_int("mwx_surv_startwave", 1, 1, 999, game::DVAR_FLAG_NONE,
					"Survival: the first wave of the match (default 1; 16 shows the repeating waves)");
				dvars::register_int("mwx_surv_break", 35, 1, 600, game::DVAR_FLAG_NONE,
					"Survival: seconds between two waves (the reference's CONST_WAVE_DELAY_TOTAL)");
				// the reference's CONST_WAVE_START_TIMEOUT: the first wave starts 5 s after the match
				dvars::register_int("mwx_surv_first_wave_delay", 5, 0, 60, game::DVAR_FLAG_NONE,
					"Survival: seconds before the first wave (the reference's CONST_WAVE_START_TIMEOUT)");
				dvars::register_string("mwx_shop_player", "0", game::DVAR_FLAG_NONE,
					"Survival shop: the split-screen half that opened it (controller index)");
				// GSC cannot run console commands (executecommand is not a H1 function - it does not
				// compile), so the survival mode asks for a bot through this dvar and the client
				// spawns it here (the same calls as bots.cpp's spawnBot command).
				dvars::register_string("mwx_surv_bots", "0", game::DVAR_FLAG_NONE,
					"Survival: 1 = spawn one bot now (the mode sets it, the client resets it)");
				dvars::callback::on_new_value("mwx_surv_bots", on_surv_bots);

				// Survival HUD + shop demo: shows both in ANY match without the survival mode, so the
				// Lua can be checked in one minute (mwx_surv_hud_demo 1 opens, 0 closes).
				command::add("mwx_surv_hud_demo", [](const command::params& params)
				{
					// the HUD/shop Lua installs on demand: ui_scripts load once in the frontend, where
					// the game HUD module does not exist yet (MAIN's first run: it never installed)
					install_survival_lua_when_running();

					const auto on = params.size() < 2 || std::strcmp(params.get(1), "0") != 0;

					auto set = [](const char* name, const char* value)
					{
						game::Dvar_SetFromStringByNameFromSource(name, value, game::DVAR_SOURCE_INTERNAL);
					};

					if (on)
					{
						set("mwx_surv_hud", "wave|3|21|7|12||42");
						set("mwx_surv_money_0", "2750");
						set("mwx_surv_money_1", "1250");
						set("mwx_surv_money", "2750");
						set("mwx_surv_reward", "485");
						set("mwx_surv_armor", "0");
						set("mwx_surv_partnerdown", "0");
						set("mwx_shop_title", "MWX_SURV_STATION_WEAPONS");
						set("mwx_shop_money", "2750");
						set("mwx_shop_items", "ammo|750|ammo;h2_ak47|3000|weapon;h2_mp5k|2000|weapon;h2_m40a3|2000|weapon");
						set("mwx_shop_player", "0");
						set("mwx_shop_open", "1");
						console::info("[survival] HUD demo on (wave 3, $2750/$1250, shop with 3 weapons)\n");
					}
					else
					{
						set("mwx_surv_hud", "");
						set("mwx_surv_money_0", "");
						set("mwx_surv_money_1", "");
						set("mwx_shop_open", "0");
						set("mwx_shop_buy", "");
						console::info("[survival] HUD demo off\n");
					}
				});

				// QUEUE-19 N34: the pre-match mode description fills its "&&1" from the score-limit
				// dvar, but the map scripts register it only on a map load - before the first map
				// the lobby showed the raw placeholder. Register the stock defaults once; an
				// existing dvar is never overwritten (a map load keeps its own values).
				const struct { const char* mode; int limit; } stock[] = {
					{"war", 75}, {"dm", 30}, {"sd", 4}, {"dom", 200},
					{"sab", 0}, {"hp", 300}, {"dz", 7500},
				};
				for (const auto& entry : stock)
				{
					const auto name = std::string("scr_") + entry.mode + "_scorelimit";
					if (game::Dvar_FindVar(name.data()) == nullptr)
					{
						game::Dvar_RegisterInt(game::generateHashValue(name.data()), name.data(),
							entry.limit, 0, 100000, game::DVAR_FLAG_NONE);
						console::info("[gamemodes] registered %s = %i (pre-match hint)\n",
							name.data(), entry.limit);
					}
				}

				// ERA-CONTRACT E5b (MODES): the era is loaded and applied before this component
				// registered its callback, so take the current state once
				refresh_hidden_modes();
			}, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(gamemodes::component)
