#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "dvars.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <mutex>
#include <string>
#include <unordered_map>

// Terminal freeze (24 Dec 2026): the main thread ends up in SL_FreeString's bucket walk
// (game+0x508120) looking for a string id that is no longer in its hash chain - the walk has no end
// condition, so the game hangs at match end while the level's script variables are released. Either
// the string was released once too often (a missing AddRef) or its characters were changed after it
// was interned (see reports\CRASH-MATCH-END.md).
//
// This component keeps a shadow reference count per script string and turns the "release below zero"
// case into one log line instead of the endless walk: a VAR_STRING release that would take a string
// below zero is logged (id, text, map) and skipped. Always on; mwx_string_guard 0 switches it off for
// an A/B run. `mwx_string_refs` prints the table.
namespace script_string_guard
{
	namespace
	{
		struct entry
		{
			int refs = 0;
			std::string text;
		};

		std::mutex table_mutex;
		std::unordered_map<unsigned int, entry> table;
		unsigned int skipped = 0;
		unsigned int logged = 0;
		bool enabled = true;

		utils::hook::detour sl_get_string_hook;
		utils::hook::detour add_ref_to_value_hook;
		utils::hook::detour remove_ref_to_value_hook;

		game::scr_string_t sl_get_string_stub(const char* str, const unsigned int user)
		{
			const auto id = sl_get_string_hook.invoke<game::scr_string_t>(str, user);

			if (enabled && id)
			{
				std::lock_guard _0(table_mutex);
				auto& slot = table[id];
				slot.refs++;

				if (slot.text.empty() && str)
				{
					slot.text = str;
				}
			}

			return id;
		}

		void add_ref_to_value_stub(const int type, const game::VariableUnion u)
		{
			if (enabled && type == game::VAR_STRING)
			{
				std::lock_guard _0(table_mutex);
				table[static_cast<unsigned int>(u.stringValue)].refs++;
			}

			add_ref_to_value_hook.invoke<void>(type, u);
		}

		void remove_ref_to_value_stub(const int type, const game::VariableUnion u)
		{
			if (!enabled || type != game::VAR_STRING)
			{
				remove_ref_to_value_hook.invoke<void>(type, u);
				return;
			}

			const auto id = static_cast<unsigned int>(u.stringValue);
			std::string text;
			bool underflow = false;

			{
				std::lock_guard _0(table_mutex);
				auto& slot = table[id];

				if (slot.refs <= 0)
				{
					underflow = true;
					text = slot.text;
				}
				else
				{
					slot.refs--;
				}
			}

			if (!underflow)
			{
				remove_ref_to_value_hook.invoke<void>(type, u);
				return;
			}

			// the release the engine would walk forever for: log it and play on
			{
				std::lock_guard _0(table_mutex);
				skipped++;
			}

			if (logged < 64)
			{
				logged++;

				const auto* map = game::Dvar_FindVar("mapname");
				const auto line = utils::string::va(
					"[mwx-strings] release below zero: id 0x%X \"%s\" map \"%s\" - release skipped\n",
					id, text.c_str(), map && map->current.string ? map->current.string : "?");
				console::warn("%s", line);
				utils::io::write_file("mwx-logs/script-string-guard.log", line, true);
			}
		}

		void dump_table()
		{
			std::lock_guard _0(table_mutex);

			unsigned int live = 0;
			unsigned int refs = 0;

			for (const auto& [id, slot] : table)
			{
				if (slot.refs > 0)
				{
					live++;
					refs += static_cast<unsigned int>(slot.refs);
				}
			}

			const auto* map = game::Dvar_FindVar("mapname");
			const auto line = utils::string::va(
				"[mwx-strings] map \"%s\": %zu tracked, %u with a positive count (%u refs), %u skipped, %u logged\n",
				map && map->current.string ? map->current.string : "?", table.size(), live, refs, skipped,
				logged);

			console::info("%s", line);
			utils::io::write_file("mwx-logs/script-string-guard.log", line, true);
		}

		class component final : public component_interface
		{
		public:
			void post_unpack() override
			{
				sl_get_string_hook.create(game::SL_GetString, sl_get_string_stub);
				add_ref_to_value_hook.create(game::AddRefToValue, add_ref_to_value_stub);
				remove_ref_to_value_hook.create(game::RemoveRefToValue, remove_ref_to_value_stub);

				scheduler::once([]()
				{
					dvars::register_bool("mwx_string_guard", true, game::DVAR_FLAG_NONE,
						"Log a script string released below zero instead of letting the engine walk forever");
					command::add("mwx_string_refs", []()
					{
						dump_table();
					});
				}, scheduler::pipeline::main);

				dvars::callback::on_new_value("mwx_string_guard", [](game::dvar_value* value)
				{
					enabled = !value || !value->enabled;
				});
			}
		};
	}
}

REGISTER_COMPONENT(script_string_guard::component)
