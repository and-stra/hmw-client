#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include <utils/hook.hpp>

namespace menu_start
{
	namespace
	{
		utils::hook::detour com_restart_hook;

		// A map start from the main menu or the console takes Com_Restart's non-lobby path, and that
		// path calls the Arxan-protected re-init at 0x1C7C80, which crashes intermittently
		// (0xC0000005 at 0x1401C7CB5: X14 spark, nola koth 19-21-05). The virtual lobby path skips
		// the call. With no map loaded the two blocks that path also skips have no work to do (a
		// render/server barrier and the sound stop), so the engine's own flag is set for the call
		// only - no game byte is patched.
		void com_restart_stub()
		{
			if (game::CL_IsCgameInitialized())
			{
				com_restart_hook.invoke<void>();
				return;
			}

			const auto previous = *game::virtualLobby_loaded;
			*game::virtualLobby_loaded = true;
			com_restart_hook.invoke<void>();
			*game::virtualLobby_loaded = previous;
		}

		class component final : public component_interface
		{
		public:
			void post_load() override
			{
				com_restart_hook.create(0x17D180_b, &com_restart_stub);
			}
		};
	}
}

REGISTER_COMPONENT(menu_start::component)
