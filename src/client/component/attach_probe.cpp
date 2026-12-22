#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include "attach_probe.hpp"
#include "command.hpp"
#include "console.hpp"

#include <utils/hook.hpp>

// SIDE-FIX-4 (22 Dec 2026): under-barrel models (the M16's grenade launcher, the masterkey) draw
// nothing, HMW's own `gl` attachment included. Everything the client itself does to weapon
// attachments / attachment tags is behind one dvar bitmask (`mwx_attach_hooks`) so the main worker
// can run one probe with the client's part switched off:
//
//   mwx_attach_hooks 0     nothing of ours touches attachments (the engine's own path only)
//   mwx_attach_hooks 31    all of it (default, the normal build)
//
// `mwx_attach_probe <weapon>` prints what the engine sees for one def: the models it would draw,
// whether those models carry the under-barrel tags, and the def's attachment list with each
// attachment's type and view model. That separates "the def does not carry the attachment",
// "the model has no tag to mount on" and "the engine does not mount type 1 at all".
namespace attach_probe
{
	namespace
	{
		game::dvar_t* attach_hooks = nullptr;

		// 0x5C82B0 = the engine's XModelGetBoneIndex (weapon.cpp hooks it; ask the engine here)

		const char* const probe_tags[] =
		{
			"tag_weapon",
			"tag_m203",
			"tag_under",
			"tag_underbarrel_sights",
			"tag_shotgun",
			"tag_launcher",
			"tag_foregrip_rail",
			"tag_rail_master_on",
			"tag_sight_on",
		};

		int current()
		{
			if (!attach_hooks)
			{
				attach_hooks = game::Dvar_FindVar("mwx_attach_hooks");
			}
			return attach_hooks ? attach_hooks->current.integer : hook_all;
		}

		bool bone_exists(const game::XModel* model, const char* tag)
		{
			if (!model)
			{
				return false;
			}

			const auto name = game::SL_FindString(tag);
			if (!name)
			{
				return false;
			}

			auto index = static_cast<char>(0);
			const auto found = utils::hook::invoke<int>(0x5C82B0_b, const_cast<game::XModel*>(model),
				name, 0u, &index);
			return found != 0;
		}

		void probe(const char* name)
		{
			if (!name || !*name)
			{
				console::info("[attach] usage: mwx_attach_probe <weapon name, e.g. h1_m16_mp>\n");
				return;
			}

			const auto* def = game::DB_FindXAssetHeader(game::ASSET_TYPE_WEAPON, name, 0).weapon;
			if (!def)
			{
				console::info("[attach] no weapon def \"%s\"\n", name);
				return;
			}

			console::info("[attach] %s: gunModel %s | %s, worldModel %s | %s, attachments %d\n",
				def->name ? def->name : "(unnamed)",
				def->gunModel && def->gunModel[0] ? def->gunModel[0]->name : "-",
				def->gunModel && def->gunModel[1] ? def->gunModel[1]->name : "-",
				def->worldModel && def->worldModel[0] ? def->worldModel[0]->name : "-",
				def->worldModel && def->worldModel[1] ? def->worldModel[1]->name : "-",
				static_cast<int>(def->numWeaponAttachments));

			const auto* vm = def->gunModel ? def->gunModel[0] : nullptr;
			const auto* wm = def->worldModel ? def->worldModel[0] : nullptr;
			for (const auto* tag : probe_tags)
			{
				console::info("[attach]   tag %-24s vm=%s wm=%s\n", tag,
					bone_exists(vm, tag) ? "yes" : "no", bone_exists(wm, tag) ? "yes" : "no");
			}

			for (auto i = 0; i < def->numWeaponAttachments; ++i)
			{
				const auto* attachment = def->attachments[i];
				if (!attachment)
				{
					console::info("[attach]   attachment %d: (null)\n", i);
					continue;
				}
				console::info("[attach]   attachment %d: %s type=%d vm=%s wm=%s\n", i,
					attachment->name ? attachment->name : "(unnamed)", static_cast<int>(attachment->type),
					attachment->viewModels && attachment->viewModels[0] ? attachment->viewModels[0]->name : "-",
					attachment->worldModels && attachment->worldModels[0] ? attachment->worldModels[0]->name : "-");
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

				dvars::register_int("mwx_attach_hooks", hook_all, 0, hook_all, game::DVAR_FLAG_NONE,
					"SIDE-FIX-4: bit 1 mwx_ model swap, 2 bone index hook, 4 thermal model, "
					"8 def attachments, 16 heartbeat (0 = engine only)");

				command::add("mwx_attach_probe", [](const command::params& params)
				{
					probe(params.size() > 1 ? params.get(1) : nullptr);
				});
			}
		};
	}

	bool enabled(const int bit)
	{
		return (current() & bit) != 0;
	}
}

REGISTER_COMPONENT(attach_probe::component)
