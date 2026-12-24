#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "dvars.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include "gsc/sl_string_scan.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <mutex>
#include <string>
#include <unordered_set>

// Terminal freeze (24 Dec 2026): the main thread ends up in SL_FreeString's bucket walk
// (game+0x508120) looking for a string id that is no longer in its hash chain - the walk has no end
// condition, so the game hangs at match end while the level's script variables are released
// (reports\CRASH-MATCH-END.md).
//
// ONE hook: SL_FreeString (ecx = id, rdx = the string's chars, r8d = length), only called when a
// string is really freed. The guard walks the id's bucket itself (sl_string_scan.hpp: same hash,
// same table, with an end condition) and logs every miss with id, text, length and map - the name
// the freeze's owner never had.
//
// DIAGNOSTIC ONLY (24 Dec, 19:25): the first version skipped the original call on a miss, so that
// one string "leaked instead of hanging". In a real session the walk missed many frees that were
// valid (the log's text is empty and the lengths do not match the bucket walk), the string table
// filled up and the game died with `MT_AllocIndex: failed memory allocation ... for script string`
// - and bot spawns stopped working before that. The guard now always calls the original; the walk
// only names the ids. mwx_string_guard 0 stops the walk (and the logging); mwx_string_refs prints
// what it has seen.
namespace script_string_guard
{
	namespace
	{
		std::mutex seen_mutex;
		std::unordered_set<unsigned int> seen_ids; // ids logged once
		unsigned int skipped = 0; // misses (logged, never skipped any more)
		unsigned int checked = 0;
		bool enabled = true;
		unsigned int last_id = 0;

		utils::hook::detour sl_free_string_hook;

		const unsigned int* string_table()
		{
			return reinterpret_cast<const unsigned int*>(0xB08FF80_b);
		}

		void sl_free_string_stub(const unsigned int id, const char* str, const unsigned int len)
		{
			if (enabled)
			{
				unsigned int steps = 0;

				if (!sl_scan::in_chain_any(string_table(), id, str, len, &steps))
				{
					{
						std::lock_guard _0(seen_mutex);
						skipped++;
						last_id = id;
					}

					if (!seen_ids.contains(id) && seen_ids.size() < 64)
					{
						seen_ids.insert(id);

						std::string text = "(no chars)";

						if (str)
						{
							text.assign(str, strnlen(str, 64));
						}

						const auto* map = game::Dvar_FindVar("mapname");
						const auto line = utils::string::va(
							"[mwx-strings] id 0x%X not in its bucket (len %u, walked %u) \"%s\" map \"%s\" - freed anyway\n",
							id, len, steps, text.c_str(), map && map->current.string ? map->current.string : "?");
						console::warn("%s", line);
						utils::io::write_file("mwx-logs/script-string-guard.log", line, true);
					}
				}
				else
				{
					std::lock_guard _0(seen_mutex);
					checked++;
				}
			}

			// always the engine's own free: skipping a valid unlink leaks the string and fills the
			// table (MT_AllocIndex ... script string)
			sl_free_string_hook.invoke<void>(id, str, len);
		}

		void print_state()
		{
			std::lock_guard _0(seen_mutex);

			const auto* map = game::Dvar_FindVar("mapname");
			const auto line = utils::string::va(
				"[mwx-strings] map \"%s\": guard %s, %u frees found, %u misses logged, %zu ids (last 0x%X)\n",
				map && map->current.string ? map->current.string : "?", enabled ? "on" : "off", checked,
				skipped, seen_ids.size(), last_id);

			console::info("%s", line);
			utils::io::write_file("mwx-logs/script-string-guard.log", line, true);
		}

		class component final : public component_interface
		{
		public:
			void post_unpack() override
			{
				// SL_FreeString: ecx = id, rdx = chars, r8d = length (game+0x508120)
				sl_free_string_hook.create(0x508120_b, sl_free_string_stub);

				scheduler::once([]()
				{
					dvars::register_bool("mwx_string_guard", true, game::DVAR_FLAG_NONE,
						"Log a script string free whose id is not in its hash bucket (never skips the free)");
					command::add("mwx_string_refs", []()
					{
						print_state();
					});
				}, scheduler::pipeline::main);

				dvars::callback::on_new_value("mwx_string_guard", [](game::dvar_value* value)
				{
					enabled = !value || value->enabled;
				});
			}
		};
	}
}

REGISTER_COMPONENT(script_string_guard::component)
