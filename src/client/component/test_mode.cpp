#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"
#include "dvars.hpp"
#include "scheduler.hpp"
#include "test_mode.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/io.hpp>

// MWX: settings for automated runs (see docs/tooling/testing.md).
//
//   mwx_test_mode 1  - windowed 960x540, muted, no mouse capture, never paused
//   -mwx-test        - the dev tools (debug HTTP server, Present screenshot hook, hang watchdog,
//                      first-chance dumps, mwx_debug_crash) are allowed; without it a normal
//                      start runs none of them (QUEUE-19 N21)
//
// The MCP start_client/start_server and the test runners pass both. Nothing changes without the
// dvar / flag, so a normal game is not affected.

namespace test_mode
{
	bool is_test_run()
	{
		static const bool value = []
		{
			const auto* command_line = GetCommandLineW();
			return command_line != nullptr &&
				std::wstring_view(command_line).find(L"-mwx-test") != std::wstring_view::npos;
		}();
		return value;
	}

	namespace
	{
		void set(const char* name, const char* value)
		{
			if (game::Dvar_FindVar(name) == nullptr)
			{
				return;
			}

			game::Dvar_SetFromStringByNameFromSource(name, value, game::DVAR_SOURCE_INTERNAL);
		}

		void apply()
		{
			if (!game::environment::is_dedi())
			{
				// small windowed resolution: the game keeps rendering when another window has focus
				set("r_fullscreen", "0");
				set("r_mode", "-1");
				set("r_customwidth", "960");
				set("r_customheight", "540");
				set("r_aspectRatio", "1");

				// NOTE: do not set in_mouse 0 here! It does not only disable the mouse, it also
				// stops the client from building usercmds at all, so injected keys (+forward,
				// +attack, ...) stop working. The mouse is not captured while the game window is
				// not focused, which is the case for automated runs.

				// muted
				set("snd_volume", "0");
				set("snd_master_volume", "0");
			}

			// never pause (a paused server would stop the match while tests run in the background)
			set("cl_paused", "0");
			set("cl_force_paused", "0");
			set("sv_paused", "0");

			console::info("[test_mode] applied (windowed 960x540, muted)\n");
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			scheduler::once([]
			{
				dvars::register_bool("mwx_test_mode", false, game::DVAR_FLAG_NONE,
					"Automated run: windowed 960x540, muted, never paused");

				if (const auto* dvar = game::Dvar_FindVar("mwx_test_mode"); dvar && dvar->current.enabled)
				{
					apply();
				}
			}, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(test_mode::component)
