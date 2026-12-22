#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "game/game.hpp"
#include "game/dvars.hpp"

#include "scheduler.hpp"

#include <utils/hook.hpp>

namespace thirdperson
{
	namespace
	{
		game::dvar_t* cg_thirdPerson = nullptr;
		game::dvar_t* cg_thirdPersonRange = nullptr;
		game::dvar_t* cg_thirdPersonAngle = nullptr;

		int update_third_person_stub(int local_client_num, game::cg_s* cgame_glob)
		{
			auto next_snap = cgame_glob->nextSnap;
			if (next_snap->ps.pm_type != game::PM_DEAD && next_snap->ps.pm_type != game::PM_DEAD_LINKED)
			{
				int other_flags = next_snap->ps.otherFlags;
				if ((other_flags & game::POF_REMOTE_EYES) == 0 && (next_snap->ps.linkFlags & game::PLF_WEAPONVIEW_ONLY) == 0)
				{
					auto client_globals = cgame_glob;
					if (!client_globals->inKillCam || client_globals->killCamEntityType == game::KC_NO_ENTITY)
					{
						if (cg_thirdPerson && cg_thirdPerson->current.enabled)
						{
							return 1;
						}

						if (!(other_flags & game::POF_FOLLOW) || client_globals->killCamEntityType != game::KC_NO_ENTITY)
							return other_flags & game::POF_COMPASS_EYES_ON;
						if (other_flags & game::POF_FOLLOW_FORCE_FIRST)
							return 0;
						if (!(other_flags & game::POF_FOLLOW_FORCE_THIRD))
							return cgame_glob->spectatingThirdPerson;
					}
				}
			}
			return 1;
		}

		void cg_offset_third_person_view_internal_stub(int local_client_num, float third_person_angle, float third_person_range, 
			const int third_person_no_yaw, const int third_person_no_pitch,
			const int limit_pitch_angles, const int look_at_killer)
		{
			third_person_angle = cg_thirdPersonAngle->current.value;
			third_person_range = cg_thirdPersonRange->current.value;
			utils::hook::invoke<void>(0x10C280_b, local_client_num, third_person_angle, third_person_range, 
				third_person_no_yaw, third_person_no_pitch, limit_pitch_angles, look_at_killer);
		}
		
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (!game::environment::is_mp())
			{
				return;
			}

			scheduler::once([]()
			{
				// SIDE-ATTACH-FIX-2 (22 Dec): flags 4 = DVAR_FLAG_CHEAT, and dvar_cheats.cpp refuses a
				// CHEAT dvar from the console while sv_cheats is off - in a Release build sv_cheats is
				// registered READ|REPLICATED, so `cg_thirdPerson 1` was silently dropped and the dvar
				// stayed 0 (the attachment sheets could never take a 3P shot). These three are
				// client-side view settings, not cheats: register them without the flag.
				cg_thirdPerson = dvars::register_bool("cg_thirdPerson", 0, game::DVAR_FLAG_NONE, "Use third person view");
				cg_thirdPersonAngle = dvars::register_float("cg_thirdPersonAngle", 356.0f, -180.0f, 360.0f, game::DVAR_FLAG_NONE,
					"The angle of the camera from the player in third person view");
				cg_thirdPersonRange = dvars::register_float("cg_thirdPersonRange", 120.0f, 0.0f, 1024.0f, game::DVAR_FLAG_NONE,
					"The range of the camera from the player in third person view");
			}, scheduler::main);

			// SIDE-ATTACH-FIX-2: one command for the test runs (and the debug interface/RPC), so a
			// sheet script does not have to know the dvar names. "mwxThirdperson 1" + "mwxThirdperson 0".
			command::add("mwxThirdperson", [](const command::params& params)
			{
				if (!cg_thirdPerson)
				{
					console::warn("mwxThirdperson: cg_thirdPerson is not registered yet\n");
					return;
				}

				if (params.size() >= 2)
				{
					const auto value = std::atoi(params.get(1));
					cg_thirdPerson->current.enabled = value != 0;
				}

				console::info("mwxThirdperson: cg_thirdPerson %s (angle %.1f, range %.1f)\n",
					cg_thirdPerson->current.enabled ? "on" : "off",
					cg_thirdPersonAngle ? cg_thirdPersonAngle->current.value : 0.0f,
					cg_thirdPersonRange ? cg_thirdPersonRange->current.value : 0.0f);
			});


			utils::hook::jump(0x1D5950_b, update_third_person_stub);
			utils::hook::call(0x10C26B_b, cg_offset_third_person_view_internal_stub);
		}
	};
}

REGISTER_COMPONENT(thirdperson::component)
