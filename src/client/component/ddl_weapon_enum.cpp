#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"
#include "ddl_weapon_enum.hpp"
#include "dvars.hpp"
#include "scheduler.hpp"
#include "stock_weapons_data.hpp"
#include "stock_weapons.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/memory.hpp>
#include <utils/string.hpp>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// Why this exists
// --------------
// `Cac.SelectEquippedWeapon` writes a class slot with Engine.SetPlayerData
// ("weaponSetups", 0, "weapon", <name>). The value is an 8 bit index into the
// playerdata DDL enum "Weapon" (228 members); a name that is not a member makes
// SetPlayerData return false, so the pick silently does nothing. The ported
// weapons (h1_* MWR, iw5_* AW) are not members.
//
// The enum repeats names at separate indices ("none" three times,
// camo016..camo062 twice, ...). A repeated index is unreachable through the name
// hash (lookups resolve to the first occurrence), so it is a free slot that can
// carry one of the ported names. QUEUE-19 (4 Dec, user): no index pinning any
// more - a class saved with the old extension breaks - and only the refs that are
// in the CAC get a slot (stock_weapons::in_cac_scope + the AW crossbow), so the
// 19 h1_* duplicate rows, the 4 out-of-scope MWR rows no longer waste one (the AW M1 Garand/MP40 rows
// were removed on 7 Dec, Q20).

namespace ddl_weapon_enum
{
	namespace
	{
		utils::memory::allocator allocator;

		unsigned int hash_djb2(const char* s)
		{
			unsigned int h = 5381;
			for (; *s; ++s) h = h * 33 + static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s)));
			return h;
		}

		unsigned int hash_fnv1a(const char* s)
		{
			unsigned int h = 0x811C9DC5u;
			for (; *s; ++s)
			{
				h ^= static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s)));
				h *= 0x1000193u;
			}
			return h;
		}

		unsigned int hash_sdbm(const char* s)
		{
			unsigned int h = 0;
			for (; *s; ++s)
				h = static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s))) + (h << 6) + (h << 16) - h;
			return h;
		}

		unsigned int hash_mul31(const char* s)
		{
			unsigned int h = 0;
			for (; *s; ++s) h = h * 31 + static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(*s)));
			return h;
		}

		struct hash_candidate
		{
			const char* name;
			unsigned int (*fn)(const char*);
		};

		const hash_candidate candidates[] = {
			{"djb2", hash_djb2},
			{"fnv1a", hash_fnv1a},
			{"sdbm", hash_sdbm},
			{"mul31", hash_mul31},
		};

		// Match the enum's own hash entries against the candidates. An entry is
		// {hash, index}; the member at that index must hash to that value.
		const hash_candidate* detect_hash(const game::DDLEnum& e)
		{
			if (!e.hashTable.list || e.hashTable.count <= 0)
			{
				return nullptr;
			}

			for (const auto& candidate : candidates)
			{
				auto checked = 0;
				auto ok = true;
				for (auto i = 0; i < e.hashTable.count && checked < 64; ++i)
				{
					const auto& entry = e.hashTable.list[i];
					if (entry.hash == 0)
					{
						continue;
					}
					if (entry.index < 0 || entry.index >= e.memberCount || !e.members[entry.index])
					{
						continue;
					}
					++checked;
					if (candidate.fn(e.members[entry.index]) != entry.hash)
					{
						ok = false;
						break;
					}
				}
				if (ok && checked > 0)
				{
					return &candidate;
				}
			}
			return nullptr;
		}

		// The enum hash table is a compact array of `count` entries **sorted by hash**
		// (lookup is a binary search). The first attempt used open addressing
		// (hash % max) and broke every name lookup.
		//
		// STAB-10 (2 Dec 2026): `max` is NOT the capacity of the game's array. QUEUE-14's
		// client PageHeap run caught the heap corruption (c0000374, clients and servers) at
		// the memmove below: inserting into the game's own array wrote past its end. The
		// table is now moved once into our own array, sized for every name we can add
		// (the enum holds at most 256 members), before the first insert.
		std::unordered_map<const game::DDLEnum*, std::pair<game::DDLHash*, int>> owned_lists;

		bool own_hash_table(game::DDLEnum& e)
		{
			auto& table = e.hashTable;
			if (!table.list || table.count < 0)
			{
				return false;
			}

			auto& [owned_list, owned_capacity] = owned_lists[&e];
			if (table.list != owned_list || table.count >= owned_capacity)
			{
				const auto capacity = std::max(table.count, 0) + 512;
				auto* list = allocator.allocate_array<game::DDLHash>(static_cast<size_t>(capacity));
				std::memcpy(list, table.list, sizeof(game::DDLHash) * static_cast<size_t>(table.count));
				table.list = list; // `max` stays the game's value
				owned_list = list;
				owned_capacity = capacity;
			}
			return true;
		}

		// WEAPONS-1 (3 Dec 2026): a reused duplicate index still had the hash entry of its old
		// name ("none", camo016, ...). The table is sorted by hash only, so the binary search
		// for "none" could land on that entry: SetPlayerData(..., "meleeWeapon", "none") stored
		// the ported weapon now at that index (h1_g3) - the deathstreak slot showed a gun. Drop
		// every entry that points at the index before it carries a new name.
		void remove_hash_index(game::DDLEnum& e, int index)
		{
			if (!own_hash_table(e))
			{
				return;
			}
			auto& table = e.hashTable;
			auto out = 0;
			for (auto i = 0; i < table.count; ++i)
			{
				if (table.list[i].index != index)
				{
					table.list[out++] = table.list[i];
				}
			}
			table.count = out;
		}

		bool insert_hash(game::DDLEnum& e, unsigned int hash, int index)
		{
			auto& table = e.hashTable;
			if (!own_hash_table(e))
			{
				return false;
			}

			auto lo = 0;
			auto hi = table.count;
			while (lo < hi)
			{
				const auto mid = (lo + hi) / 2;
				if (table.list[mid].hash < hash)
				{
					lo = mid + 1;
				}
				else
				{
					hi = mid;
				}
			}

			std::memmove(&table.list[lo + 1], &table.list[lo],
				sizeof(game::DDLHash) * static_cast<size_t>(table.count - lo));
			table.list[lo].hash = hash;
			table.list[lo].index = index;
			++table.count;
			return true;
		}

		// Era mwr offers every stock gun, era hmw only the ones above (HMW has the others as h2_*), so
		// HMW's enum lacks these and a class of era mwr could not store them. APPEND ONLY, never
		// reorder: a saved class holds the index. They come after era hmw's names, whose indices stay.
		constexpr const char* era_mwr_weapons[] =
		{
			"h1_ak47", "h1_g36c", "h1_m16", "h1_m4", "h1_ak74u", "h1_mp5", "h1_p90", "h1_uzi", "h1_rpd",
			"h1_m1014", "h1_winchester1200", "h1_barrett", "h1_m21", "h1_m40a3", "h1_beretta", "h1_usp",
			"h1_colt45", "h1_deserteagle", "h1_deserteagle55", "h1_feblmg", "h1_junsho", "h1_febsnp",
			"h1_janpst", "h1_meleebottle", "h1_meleefeb5", "h1_meleejun4", "h1_meleejun5", "h1_meleejun6",
		};

		// The perks HMW's enum dropped: Stopping Power (eras mwr and mw2) and the RPG perk (era mwr).
		constexpr const char* era_perks[] =
		{
			"specialty_bulletdamage", "rpg_mp", "specialty_bulletdamage_pro", "specialty_explosivedamage_pro",
		};

		game::DDLEnum* find_enum(game::DDLDef* def, const char* name)
		{
			for (auto e = 0; e < def->enumCount; ++e)
			{
				auto& enumeration = def->enumList[e];
				if (enumeration.name && std::strcmp(enumeration.name, name) == 0)
				{
					return &enumeration;
				}
			}
			return nullptr;
		}
	}

	// perk slots are 8 bit indices too; HMW's enum has 70 members
	void append_perks(game::DDLDef* def)
	{
		auto* enumeration = find_enum(def, "Perk");
		const auto* hash = enumeration ? detect_hash(*enumeration) : nullptr;
		if (!hash)
		{
			return;
		}

		std::vector<const char*> members(enumeration->members, enumeration->members + enumeration->memberCount);
		for (const auto* name : era_perks)
		{
			const auto present = std::any_of(members.begin(), members.end(), [&](const char* member)
			{
				return member && std::strcmp(member, name) == 0;
			});
			if (!present && members.size() < 256)
			{
				members.push_back(name);
				insert_hash(*enumeration, hash->fn(name), static_cast<int>(members.size()) - 1);
			}
		}

		auto* array = allocator.allocate_array<const char*>(members.size());
		std::memcpy(array, members.data(), sizeof(const char*) * members.size());
		enumeration->members = array;
		enumeration->memberCount = static_cast<int>(members.size());
	}

	nlohmann::json extend_def(game::DDLDef* def)
	{
		auto* enumeration = find_enum(def, "Weapon");
		if (!enumeration)
		{
			return nlohmann::json{{"error", "no Weapon enum"}};
		}

		// names already in the enum -> first index
		std::unordered_map<std::string, int> first_index;
		first_index.reserve(static_cast<size_t>(enumeration->memberCount) * 2);
		std::vector<int> free_slots;
		for (auto i = 0; i < enumeration->memberCount; ++i)
		{
			const auto* member = enumeration->members[i];
			if (member == nullptr || member[0] == '\0')
			{
				free_slots.push_back(i);
				continue;
			}
			const auto inserted = first_index.emplace(member, i);
			if (!inserted.second)
			{
				// a repeated name: this index is unreachable through the hash
				free_slots.push_back(i);
			}
		}

		const auto* hash = detect_hash(*enumeration);

		// our weapon base names (the class stores the name without _mp)
		// QUEUE-19 (4 Dec): only the refs that are actually in the CAC get a slot. The old code
		// gave one to every stock row, which wasted 19 slots on the h1_* duplicates HMW already
		// offers as h2_*, 4 on the out-of-scope MWR rows (janpst/junsho/feblmg/febsnp) and 2 on
		// the AW M1 Garand/MP40 (removed 7 Dec, Q20 - no rows, no slots). The AW crossbow stays (part 9: in scope as a sniper); the AW
		// combat knife is an HMW-native member and is not listed any more (its CAC row is gone).
		std::vector<std::string> wanted;
		std::unordered_map<std::string, bool> seen;
		for (const auto& row : stock_weapons::rows)
		{
			const auto* ref = row[4];
			if (!ref || !ref[0] || seen[ref])
			{
				continue;
			}
			seen[ref] = true;
			if (!stock_weapons::in_cac_scope(ref) && std::strcmp(ref, "iw5_exocrossbow") != 0)
			{
				continue;
			}
			wanted.emplace_back(ref);
		}

		for (const auto* name : era_mwr_weapons)
		{
			// `seen` also holds the rows era hmw leaves out, which are the ones wanted here
			if (std::find(wanted.begin(), wanted.end(), name) == wanted.end())
			{
				wanted.emplace_back(name);
			}
		}

		nlohmann::json added = nlohmann::json::array();
		nlohmann::json present = nlohmann::json::array();
		nlohmann::json skipped = nlohmann::json::array();
		auto duplicates_used = 0;
		auto appended = 0;

		// The class slot is an 8 bit enum index, so the enum can hold at most 256
		// members. Repeated names give 51 free indices; the rest is appended until 256.
		constexpr auto enum_capacity = 256;

		// write into one new array so the game's own member list stays untouched
		std::vector<const char*> members(enumeration->members, enumeration->members + enumeration->memberCount);

		for (const auto& name : wanted)
		{
			if (first_index.find(name) != first_index.end())
			{
				present.push_back(name);
				continue;
			}

			int slot = -1;
			if (duplicates_used < static_cast<int>(free_slots.size()))
			{
				slot = free_slots[duplicates_used++];
			}
			else if (static_cast<int>(members.size()) < enum_capacity)
			{
				slot = static_cast<int>(members.size());
				members.push_back(nullptr);
				++appended;
			}
			else
			{
				skipped.push_back(name);
				continue;
			}

			members[slot] = allocator.duplicate_string(name);
			first_index[name] = slot;
			added.push_back(name);

			if (hash)
			{
				remove_hash_index(*enumeration, slot);
				insert_hash(*enumeration, hash->fn(name.c_str()), slot);
			}
		}

		if (!added.empty())
		{
			auto* array = allocator.allocate_array<const char*>(members.size());
			std::memcpy(array, members.data(), sizeof(const char*) * members.size());
			enumeration->members = array;
			enumeration->memberCount = static_cast<int>(members.size());
		}

		return nlohmann::json{
			{"enum_count", enumeration->memberCount},
			{"free_slots", free_slots.size()},
			// QUEUE-19: slots left after this run (unused duplicate indices + room up to 256)
			{"free_after", static_cast<int>(free_slots.size()) - duplicates_used
				+ (enum_capacity - static_cast<int>(members.size()))},
			{"appended", appended},
			{"capacity", enum_capacity},
			{"hash", hash ? hash->name : "none"},
			{"added", std::move(added)},
			{"present", std::move(present)},
			{"skipped", std::move(skipped)},
		};
	}

	// --- deterministic patching (REPLY-CLEANUP-6) --------------------------------
	//
	// The class read goes through CL_PlayerData_GetDDLBuffer; the lobby and the match each have their
	// own DDL instance, so a timer that patches "the" enum could run after getloadout already read
	// the class (the crossbow then came back as the class's default secondary). Patch the def the
	// getter returns, once per def, so every read - lobby or match - sees the extended enum.

	utils::hook::detour get_ddl_buffer_hook;
	std::unordered_set<const void*> patched_defs;

	nlohmann::json extend_once(game::DDLDef* def)
	{
		if (def == nullptr || patched_defs.contains(def))
		{
			return {};
		}

		auto report = extend_def(def);
		if (!report.contains("enum_count"))
		{
			return report;
		}

		append_perks(def);
		patched_defs.insert(def);
		return report;
	}

	bool get_ddl_buffer_stub(game::DDLContext* context, int controller, int a3, int stats_group)
	{
		const auto result = get_ddl_buffer_hook.invoke<bool>(context, controller, a3, stats_group);
		if (result && context != nullptr && context->def != nullptr)
		{
			const auto report = extend_once(const_cast<game::DDLDef*>(context->def));
			if (report.contains("enum_count"))
			{
				std::string skipped;
				for (const auto& name : report["skipped"])
				{
					if (!skipped.empty()) skipped += ",";
					skipped += name.get<std::string>();
				}
				console::info("[ddl] weapon enum patched: %i members, added %i, appended %i, skipped %i [%s], %i free after\n",
					report["enum_count"].get<int>(), static_cast<int>(report["added"].size()),
					report["appended"].get<int>(), static_cast<int>(report["skipped"].size()),
					skipped.data(), report["free_after"].get<int>());
			}
		}
		return result;
	}

	// Used by the debug server's RPC (reports the current def's enum).
	nlohmann::json extend()
	{
		game::DDLContext context{};
		const auto stats_source = game::LiveStorage_GetActiveStatsSource(0);
		if (!get_ddl_buffer_hook.invoke<bool>(&context, 0, 0, stats_source) || !context.def)
		{
			return nlohmann::json{{"error", "no playerdata ddl"}};
		}
		return extend_def(const_cast<game::DDLDef*>(context.def));
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			dvars::register_bool("mwx_cac_enum", true, game::DVAR_FLAG_NONE,
				"Add the ported weapon names to the playerdata Weapon enum (CAC storage)");
			get_ddl_buffer_hook.create(game::CL_PlayerData_GetDDLBuffer, get_ddl_buffer_stub);

			// Fallback only (the hook above is the deterministic path): patch whatever def the stats
			// source has, once per def, no per-tick logging.
			scheduler::loop([]()
			{
				const auto* enabled = game::Dvar_FindVar("mwx_cac_enum");
				if (!enabled || !enabled->current.enabled)
				{
					return;
				}

				game::DDLContext context{};
				const auto stats_source = game::LiveStorage_GetActiveStatsSource(0);
				if (!get_ddl_buffer_hook.invoke<bool>(&context, 0, 0, stats_source) || !context.def)
				{
					return;
				}

				extend_once(const_cast<game::DDLDef*>(context.def));
			}, scheduler::pipeline::main, std::chrono::seconds(2));
		}
	};
}

REGISTER_COMPONENT(ddl_weapon_enum::component)
