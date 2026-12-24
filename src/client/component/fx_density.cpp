#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <cmath>
#include <string>

// The snow storm of mp_radar (Modern Warfare 3 "Outpost") is far too thick in H1, although the port's
// effects are MW3's byte for byte (reports\ERA\mp-radar-snow.md). `mwx_fx_density` thins the storms in
// the table below and nothing else: 1 = the port's own numbers, 0.5 = half as many sprites.
//
// A looping element spawns a sprite every `intervalMsec` until it has spawned `count` of them, and the
// storms run for ever (count = INT_MAX). So the interval is what sets the density. (The first version
// scaled the count, which changed nothing on a storm, and it did so for every effect of every map.)
namespace fx_density
{
	namespace
	{
		struct storm_t
		{
			const char* map;
			const char* effects; // name prefix
		};

		constexpr storm_t storms[] =
		{
			{"mp_radar", "snow/"},
		};

		game::dvar_t* density_dvar = nullptr;

		struct written_t
		{
			int original;
			int scaled;
		};

		// what we wrote, by element: a map zone that was loaded again has its own numbers back, a map that
		// was only restarted still has ours
		std::unordered_map<const game::FxElemDef*, written_t> written;
		std::string applied_map;
		float applied_value = 1.0f;

		const storm_t* find_storm(const std::string& map)
		{
			for (const auto& storm : storms)
			{
				if (map == storm.map)
				{
					return &storm;
				}
			}

			return nullptr;
		}

		std::string current_map()
		{
			const auto* map = game::Dvar_FindVar("mapname");
			return (map && map->current.string) ? map->current.string : "";
		}

		void apply(const storm_t& storm, const float density)
		{
			auto elements = 0;
			auto effects = 0;
			fastfiles::enum_assets(game::ASSET_TYPE_FX, [&](const game::XAssetHeader header)
			{
				auto* effect = header.fx;
				if (!effect || !effect->name || !effect->elemDefs ||
					!std::string_view(effect->name).starts_with(storm.effects))
				{
					return;
				}

				effects++;
				for (auto i = 0; i < effect->elemDefCountLooping; ++i)
				{
					auto& element = effect->elemDefs[i];
					auto& interval = element.spawn.looping.intervalMsec;
					if (interval <= 0)
					{
						continue;
					}

					const auto entry = written.find(&element);
					const auto original = entry != written.end() && entry->second.scaled == interval
						                      ? entry->second.original
						                      : interval;
					interval = std::max(1, static_cast<int>(std::lround(static_cast<float>(original) / density)));
					written[&element] = {original, interval};
					elements++;
				}
			}, true);

			console::info("[fx] %s: density %.2f on %d effect(s), %d looping element(s)\n", storm.map, density,
				effects, elements);
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			density_dvar = dvars::register_float("mwx_fx_density", 1.0f, 0.05f, 4.0f,
				game::DVAR_FLAG_NONE,
				"Particle density of the storm on Outpost (1.0 = the numbers of the port)");

			scheduler::loop([]()
			{
				if (!density_dvar || !game::SV_Loaded())
				{
					applied_map.clear();
					return;
				}

				const auto map = current_map();
				const auto density = density_dvar->current.value;
				if (map == applied_map && std::fabs(density - applied_value) < 0.001f)
				{
					return;
				}

				if (const auto* storm = find_storm(map))
				{
					apply(*storm, density);
				}
				else
				{
					written.clear();
				}

				applied_map = map;
				applied_value = density;
			}, scheduler::pipeline::main, 1s);
		}
	};
}

REGISTER_COMPONENT(fx_density::component)
