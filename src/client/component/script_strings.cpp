#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "scheduler.hpp"
#include "script_strings.hpp"

#include "game/game.hpp"

#include <utils/io.hpp>
#include <utils/string.hpp>

// S2 / ST-1 (7 Dec): usage of the engine's script-string table. The table has 65536 entries; when
// its free list is empty the engine stops with Sys_Error "exceeded maximum number of script
// strings" (SL_GetStringOfSize, game+0x508C9B / +0x508E2F: the free-list head is entry 0 of the
// hash table at game+0xB08FF80, 8 bytes per entry, the low 18 bits of the first dword link the
// next free entry). Counting the free list gives the used count.
namespace script_strings
{
	namespace
	{
		constexpr unsigned int table_size = 0x10000;
		constexpr unsigned int link_mask = 0x3FFFF;
		int peak_used = -1;
	}

	int used()
	{
		const auto* table = reinterpret_cast<const unsigned int*>(0xB08FF80_b);
		unsigned int free = 0;
		auto next = table[0] & link_mask;
		while (next != 0)
		{
			if (next >= table_size || ++free > table_size)
			{
				return -1; // the table is being changed right now (another thread) or not set up
			}
			next = table[next * 2] & link_mask;
		}
		return static_cast<int>(table_size - free);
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

			command::add("mwx_sl_usage", []
			{
				console::info("[sl] script strings used: %i / %u (peak %i)\n", used(), table_size, peak_used);
			});

			// one line a minute in a log, and a warning when the table gets close to full
			scheduler::loop([]
			{
				const auto value = used();
				if (value < 0)
				{
					return;
				}
				const auto mapname = game::Dvar_FindVar("mapname");
				const char* map = (mapname && mapname->current.string) ? mapname->current.string : "?";
				utils::io::write_file("mwx-logs/script-strings.log",
					utils::string::va("%llu s %s used %i\n", GetTickCount64() / 1000, map, value), true);
				if (value > peak_used)
				{
					peak_used = value;
				}
				if (value > 60000)
				{
					console::warn("[sl] script strings %i / %u: close to the engine limit\n", value, table_size);
				}
			}, scheduler::pipeline::main, 60s);
		}
	};
}

REGISTER_COMPONENT(script_strings::component)
