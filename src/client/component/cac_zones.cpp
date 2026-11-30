#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "scheduler.hpp"

#include "game/dvars.hpp"

// The startup list is limited to 9 zones (docs/investigations/zone-load-stall.md), and
// hmw_mwr_weapons cannot share a session with hmw_nightshade at startup: with both loaded the
// virtual lobby load stalls at mp_vlobby_room_path (reproducible, any order, 7 or 8 zones).
//
// hmw_nightshade carries the names, icons and preview models of HMW's DLC weapons (CM901, L118A,
// AS50, D25S, MSR, M320 GLM, KSG, ...). It is loaded while Create-a-Class is open instead and
// released when the class menu closes - a map still loads after a visit (verified with
// zone_load/zone_unload over the debug RPC).
//
// The ui_script side (data/mwx/ui_scripts/cac_weapons/__init__.lua) runs the command:
//   Engine.ExecNow("mwx_cac_zone 1") when a class menu opens, 0 when the lobby menu opens.
namespace cac_zones
{
	namespace
	{
		constexpr auto zone_name = "hmw_nightshade";
		bool zone_loaded = false;

		void set_loaded(const bool want)
		{
			if (want == zone_loaded)
			{
				return;
			}

			if (want)
			{
				zone_loaded = fastfiles::load_zone(zone_name);
			}
			else
			{
				zone_loaded = !fastfiles::unload_zone(zone_name, true);
			}

			console::info("[cac] %s %s\n", zone_name, zone_loaded ? "loaded" : "released");
		}

		class component final : public component_interface
		{
		public:
			void post_unpack() override
			{
				dvars::register_bool("mwx_cac_zones", true, game::DVAR_FLAG_NONE,
					"Load HMW's DLC content zone while Create-a-Class is open");

				command::add("mwx_cac_zone", [](const command::params& params)
				{
					const auto* dvar = game::Dvar_FindVar("mwx_cac_zones");
					if (dvar != nullptr && !dvar->current.enabled)
					{
						return;
					}

					const auto value = params.size() > 1 ? atoi(params[1]) : 1;
					// Loading it right as the class menu opens can land in the middle of the
					// virtual-lobby settle and wedge the load; a couple of seconds later is safe
					// (the CAC itself builds its lists from the tables, which are re-read when the
					// zone is in).
					scheduler::once([value]
					{
						set_loaded(value != 0);
					}, scheduler::pipeline::main, value != 0 ? 2500ms : 500ms);
				});
			}
		};
	}
}

REGISTER_COMPONENT(cac_zones::component)
