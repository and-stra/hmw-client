#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>

#include <cmath>
#include <string>

// MWX v16 item 4: the radar (Modern Warfare 3 "Outpost") snow storm.
//
// The port's data is byte-identical to MW3's (the effect JSON, the fxmap and the spawn script - see
// reports\ERA\mp-radar-snow.md), so the strength a player sees is what H1 makes of the same numbers.
// This component gives the effect density a switch: `mwx_fx_density` (default 1.0 = today, nothing
// is touched). A value below 1 thins the looping particle spawns of every effect, above 1 thickens
// them. It only ever changes `spawn.looping.count` of the looping elements, never the timing, the
// radius or the one-shot effects (impacts, explosions), so gameplay effects are untouched.
//
// The scale is applied to the fx assets that are loaded at that moment; a map change loads the
// effect again, so the scheduler re-applies it once per map when the value is not 1.0.
namespace fx_density
{
	namespace
	{
		game::dvar_t* density_dvar = nullptr;
		std::string applied_map;
		float applied_value = 1.0f;

		int scaled_elements(game::FxEffectDef* effect, const float density)
		{
			if (!effect || !effect->elemDefs || effect->elemDefCountLooping <= 0)
			{
				return 0;
			}

			auto changed = 0;
			for (auto i = 0; i < effect->elemDefCountLooping; ++i)
			{
				auto& elem = effect->elemDefs[i];
				const auto count = elem.spawn.looping.count;
				if (count <= 0)
				{
					continue;
				}

				const auto wanted = static_cast<int>(std::lround(static_cast<float>(count) * density));
				const auto next = wanted < 1 ? 1 : wanted;
				if (next != count)
				{
					elem.spawn.looping.count = next;
					changed++;
				}
			}

			return changed;
		}

		void apply()
		{
			if (!density_dvar)
			{
				return;
			}

			const auto density = density_dvar->current.value;
			if (density <= 0.0f || std::fabs(density - 1.0f) < 0.001f)
			{
				return;
			}

			auto effects = 0;
			auto elements = 0;
			fastfiles::enum_assets(game::ASSET_TYPE_FX, [&](const game::XAssetHeader header)
			{
				const auto changed = scaled_elements(header.fx, density);
				if (changed)
				{
					effects++;
					elements += changed;
				}
			}, true);

			console::info("[fx] density %.2f: %d effect(s), %d looping element(s) scaled\n", density,
				effects, elements);
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			density_dvar = dvars::register_float("mwx_fx_density", 1.0f, 0.05f, 4.0f,
				game::DVAR_FLAG_SAVED,
				"Particle density of the looping effects (1.0 = the assets as they are)");

			command::add("mwx_fx_apply", []()
			{
				applied_map.clear();
				apply();
			});

			// once per map, after the map's zones are in, and only when the value is not 1.0
			scheduler::loop([]()
			{
				if (!density_dvar || !game::SV_Loaded())
				{
					return;
				}

				const auto density = density_dvar->current.value;
				if (std::fabs(density - 1.0f) < 0.001f)
				{
					return;
				}

				const auto* map = game::Dvar_FindVar("mapname");
				const std::string name = (map && map->current.string) ? map->current.string : "";
				if (name == applied_map && std::fabs(density - applied_value) < 0.001f)
				{
					return;
				}

				applied_map = name;
				applied_value = density;
				apply();
			}, scheduler::pipeline::main, 2s);
		}
	};
}

REGISTER_COMPONENT(fx_density::component)
