#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "armies.hpp"
#include "load_timing.hpp"

#include "game/game.hpp"

#include <utils/hook.hpp>
#include <utils/string.hpp>

#include <intrin.h>

// A lobby's START GAME ended with "EXE_SERVER_IS_DIFFERENT_CHECKSUM" (25 Dec, eras hmw and mwr).
// The engine hashes seven string tables (0x2C39E0: perktable, allChallengesTable, scriptClientData,
// omnvars, spawnMod + the two cached table pointers of 0x626C0). The client sends the hash with its
// connect request, the server hashes again and refuses a different value. The costume model table is
// one of the seven, and armies.cpp builds it per map (only the two armies of the map that loads fit
// into the engine's 256 shirts): the client hashed 2488 rows, the server 2477. The hash now always
// uses the zone's own table - the same on both sides, and on every PC of a LAN game with the same
// files. The log line per table names the culprit if another table ever changes between the calls.
namespace connect_checksum
{
	namespace
	{
		utils::hook::detour table_checksum_hook;

		uint32_t table_checksum_stub(const game::StringTable* table, const uint32_t seed)
		{
			const auto caller = reinterpret_cast<size_t>(_ReturnAddress());
			const auto in_set = caller >= 0x2C39E0_b && caller <= 0x2C3A92_b;
			const auto in_tail = caller >= 0x626C0_b && caller <= 0x626E4_b;
			if (!in_set && !in_tail)
			{
				return table_checksum_hook.invoke<uint32_t>(table, seed);
			}

			const auto rows = table ? table->rowCount : -1;
			table = armies::original_stringtable(table);
			const auto result = table_checksum_hook.invoke<uint32_t>(table, seed);
			load_timing::log_line(utils::string::va("[connect checksum] %-28s %p %d rows (used %d) seed %08X -> %08X",
					table && table->name ? table->name : "?", table, table ? table->rowCount : -1,
					rows, seed, result));

			return result;
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (game::environment::is_dedi())
			{
				return;
			}

			table_checksum_hook.create(0x5A0950_b, table_checksum_stub);
		}
	};
}

REGISTER_COMPONENT(connect_checksum::component)
