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
// ONE hook: SL_FreeString (ecx = id, rdx = the string's header, r8d = length), only called when a
// string is really freed. The guard walks the id's bucket exactly as the engine does
// (sl_string_scan.hpp: the text at +8, the signed char hash, the bucket slot as the chain head) and
// logs every miss with id, text, length and map - the name the freeze's owner never had.
//
// v9: the walk uses the engine's own hash, read off the real instructions (runtime dump,
// tools\string-scan\check-engine-code.py). "Not found" can now only mean the id is not in its bucket
// - the case the engine's loop cannot survive (it falls into the free list: link 0 -> entry 0 ->
// entry 0 ...). Only then is the unlink skipped (that string leaks once); every valid free is found
// and runs the original unchanged.
//
// History: v7 hashed the pointer SL_FreeString gets (not +8) with unsigned chars, so it missed valid
// frees; with the skip that filled the string table (`MT_AllocIndex ... script string`, bot spawns
// stopped working). v8 made it diagnostic only. v9 is exact, so the skip is safe again.
// mwx_string_guard 0 stops the walk; mwx_string_refs prints what it has seen.
namespace script_string_guard
{
	namespace
	{
		std::mutex seen_mutex;
		std::unordered_set<unsigned int> seen_ids; // ids logged once
		unsigned int skipped = 0; // ids that were not in their bucket (the unlink was skipped)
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

				if (!sl_scan::in_chain(string_table(), id, str, len, &steps))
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
						const auto* chars = sl_scan::text_of(str);

						if (chars)
						{
							text.assign(chars, strnlen(chars, 64));
						}

						const auto* map = game::Dvar_FindVar("mapname");
						const auto line = utils::string::va(
							"[mwx-strings] id 0x%X not in its bucket (len %u, walked %u) \"%s\" map \"%s\" - unlink skipped\n",
							id, len, steps, text.c_str(), map && map->current.string ? map->current.string : "?");
						console::warn("%s", line);
						utils::io::write_file("mwx-logs/script-string-guard.log", line, true);
					}

					// the engine's walk would never end (it falls into the free list): this one
					// string leaks instead of the game hanging
					return;
				}

				std::lock_guard _0(seen_mutex);
				checked++;
			}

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
