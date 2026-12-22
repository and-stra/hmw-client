#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "command.hpp"
#include "console.hpp"
#include "scheduler.hpp"
#include "ui_scripting.hpp"

#include <utils/string.hpp>

namespace menu_keys
{
	namespace
	{
		// SIDE-MENU-KEYS (22 Dec 2026): Q / E switch the tab bar of a LUI menu.
		//
		// The engine turns keys into the UI button events the menus listen to ("button_shoulderl",
		// "button_left", ...) through a fixed table (LUI\luibindbutton.dec.lua GetButtonEventName,
		// LUI\cod.dec.lua ButtonMap): letter keys are not in it, so a keyboard player cannot reach
		// HMW's tab bars (LUI.MenuBuilder "MFTabManager") at all - they only react to the gamepad
		// shoulder buttons. The client is the only place that can see a plain letter key, so it
		// watches Q/E while a menu has the keyboard and forwards the intent to the shared UI helper
		// (data\mwx\ui_scripts\menu_keys\__init__.lua), which sends the same tab change the shoulder
		// buttons send. Q/E stay the player's lean keys in game: nothing is rebound or consumed.
		//
		// keyCatchers bits (h1-mod menus.cpp/game_console.cpp use the same values): 0x1 console,
		// 0x10 a LUI menu has the keyboard.
		constexpr int catcher_console = 0x1;
		constexpr int catcher_menu = 0x10;

		int previous_q = 0;
		int previous_e = 0;

		bool menu_has_keyboard()
		{
			const auto catchers = *game::keyCatchers;
			return (catchers & catcher_menu) != 0 && (catchers & catcher_console) == 0;
		}

		void forward(const char* direction)
		{
			// LUI must not run while it is (re)loaded; eval() checks that itself and reports it
			ui_scripting::eval(utils::string::va(
				"if LUI and LUI.MWXMenuKeys then LUI.MWXMenuKeys.OnKey(\"%s\") end", direction), nullptr, nullptr);
		}

		void poll()
		{
			// keynums are ASCII for letters (structs.hpp keyNum_t: K_SPACE 0x20, K_GRAVE 0x60 ...)
			const auto q = game::playerKeys[0].keys['Q'].down;
			const auto e = game::playerKeys[0].keys['E'].down;

			if (menu_has_keyboard())
			{
				if (q && !previous_q)
				{
					forward("prev");
				}
				if (e && !previous_e)
				{
					forward("next");
				}
			}

			previous_q = q;
			previous_e = e;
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

			// the LUI pipeline runs inside the hks (Lua) frame, so eval() is safe there
			scheduler::loop(poll, scheduler::pipeline::lui);

			// for the READY-file checks: the same two actions without touching the keyboard
			command::add("mwx_menutab_prev", [] { forward("prev"); });
			command::add("mwx_menutab_next", [] { forward("next"); });
		}
	};
}

REGISTER_COMPONENT(menu_keys::component)
