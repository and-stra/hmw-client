#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"
#include "command.hpp"
#include "console.hpp"
#include "scheduler.hpp"

// NIGHT2-SIDE-4 (23 Dec 2026): find who overwrites the spot-light shadow geometry.
//
// A map with spot lights crashes in 0x14064D7C8: at level start a light's `smodelIndex` list
// holds sane static-model indices (dome, light 8: [384 385 386 387 ...], 11 entries), at the
// crash the first entry is a value no smodel has. The list is part of the GfxWorld's shadow
// geometry, which the renderer reads every frame:
//
//   world      = *[0xE973AE0]            (GfxWorld*, the same global map_patches.cpp reads)
//   light i    = world->shadowGeom[i]    (GfxShadowGeometry, 24 bytes, offset 1840 in GfxWorld)
//     +0 surfaceCount (u16), +2 smodelCount (u16), +8 sortedSurfIndex (u32*), +0x10 smodelIndex (u16*)
//
// `mwx_shadowwatch 1` copies every light's smodelIndex and sortedSurfIndex list, then compares
// them every frame; the first difference is logged with the light, the element, the old and new
// value and the frame number, and the old value is written back (so the watch keeps the map
// running and reports every writer instead of only the first). `mwx_shadowwatch 0` stops and
// prints the totals; `mwx_shadowdump` prints the current lists without watching.
namespace shadow_watch
{
	namespace
	{
		game::symbol<game::GfxWorld*> s_world{0xE973AE0};

		constexpr int max_lights = 64;      // a map has far fewer primary lights
		constexpr int max_logs = 16;        // stop logging after this many differences (keep restoring)
		constexpr unsigned short max_smodels = 4096;

		struct light_copy
		{
			int light{0};
			std::vector<unsigned short> smodels;
			std::vector<unsigned int> surfs;
			const unsigned short* smodel_ptr{nullptr};
			const unsigned int* surf_ptr{nullptr};
		};

		std::vector<light_copy> baseline;
		bool watching = false;
		unsigned long long frame_number = 0;
		unsigned long long changes = 0;
		int logs = 0;

		game::GfxWorld* world()
		{
			return *s_world;
		}

		game::GfxShadowGeometry* geoms()
		{
			const auto* gfx_world = world();
			return gfx_world ? gfx_world->shadowGeom : nullptr;
		}

		void take_snapshot()
		{
			baseline.clear();
			logs = 0;
			changes = 0;
			frame_number = 0;

			auto* geom = geoms();
			if (!geom)
			{
				console::info("[shadow] no GfxWorld/shadowGeom yet (load a map first)\n");
				return;
			}

			for (int i = 0; i < max_lights; ++i)
			{
				const auto& light = geom[i];
				if (!light.smodelIndex || light.smodelCount == 0 || light.smodelCount > max_smodels)
				{
					continue;
				}

				light_copy copy;
				copy.light = i;
				copy.smodel_ptr = light.smodelIndex;
				copy.smodels.assign(light.smodelIndex, light.smodelIndex + light.smodelCount);
				if (light.sortedSurfIndex && light.surfaceCount > 0)
				{
					copy.surf_ptr = light.sortedSurfIndex;
					copy.surfs.assign(light.sortedSurfIndex, light.sortedSurfIndex + light.surfaceCount);
				}
				baseline.push_back(std::move(copy));
			}

			console::info("[shadow] watching %zu light(s) of %d checked\n", baseline.size(), max_lights);
			for (const auto& copy : baseline)
			{
				console::info("[shadow] light %d: smodelCount %zu sortedSurfCount %zu first smodels",
					copy.light, copy.smodels.size(), copy.surfs.size());
				for (size_t k = 0; k < copy.smodels.size() && k < 6; ++k)
				{
					console::info(" %u", copy.smodels[k]);
				}
				console::info("\n");
			}
			watching = !baseline.empty();
		}

		void report(const light_copy& copy, const char* what, const size_t index, const unsigned int old_value,
			const unsigned int new_value)
		{
			++changes;
			if (logs >= max_logs)
			{
				return;
			}
			++logs;
			console::info("[shadow] light %d %s[%zu]: %u -> %u at frame %llu (restored)\n",
				copy.light, what, index, old_value, new_value, frame_number);
		}

		void tick()
		{
			if (!watching)
			{
				return;
			}

			++frame_number;
			auto* geom = geoms();
			if (!geom)
			{
				watching = false;
				console::info("[shadow] world unloaded, watch stopped\n");
				return;
			}

			for (auto& copy : baseline)
			{
				auto& light = geom[copy.light];

				// a different buffer means the renderer re-allocated the geometry (a new
				// snapshot is the only safe baseline then, never a write into the new buffer)
				if (light.smodelIndex != copy.smodel_ptr || light.sortedSurfIndex != copy.surf_ptr)
				{
					console::info("[shadow] light %d: buffer moved (smodel %p -> %p, surf %p -> %p) at "
						"frame %llu, re-snapshotting\n", copy.light, static_cast<const void*>(copy.smodel_ptr),
						static_cast<const void*>(light.smodelIndex), static_cast<const void*>(copy.surf_ptr),
						static_cast<const void*>(light.sortedSurfIndex), frame_number);
					take_snapshot();
					return;
				}

				if (light.smodelIndex)
				{
					for (size_t k = 0; k < copy.smodels.size(); ++k)
					{
						const auto now = light.smodelIndex[k];
						if (now != copy.smodels[k])
						{
							report(copy, "smodelIndex", k, copy.smodels[k], now);
							light.smodelIndex[k] = copy.smodels[k];
						}
					}
				}

				if (light.sortedSurfIndex)
				{
					for (size_t k = 0; k < copy.surfs.size(); ++k)
					{
						const auto now = light.sortedSurfIndex[k];
						if (now != copy.surfs[k])
						{
							report(copy, "sortedSurfIndex", k, copy.surfs[k], now);
							light.sortedSurfIndex[k] = copy.surfs[k];
						}
					}
				}
			}
		}

		void dump()
		{
			auto* geom = geoms();
			if (!geom)
			{
				console::info("[shadow] no GfxWorld/shadowGeom yet\n");
				return;
			}

			int lights = 0;
			for (int i = 0; i < max_lights; ++i)
			{
				const auto& light = geom[i];
				if (!light.smodelIndex || light.smodelCount == 0 || light.smodelCount > max_smodels)
				{
					continue;
				}
				++lights;
				console::info("[shadow] light %d: smodelCount %u surfaceCount %u smodels",
					i, light.smodelCount, light.surfaceCount);
				for (unsigned short k = 0; k < light.smodelCount && k < 12; ++k)
				{
					console::info(" %u", light.smodelIndex[k]);
				}
				console::info("\n");
			}
			console::info("[shadow] %d light(s) with smodel lists\n", lights);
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

			command::add("mwx_shadowwatch", [](const command::params& params)
			{
				const auto value = params.size() > 1 ? atoi(params[1]) : 1;
				if (value != 0)
				{
					take_snapshot();
					return;
				}

				watching = false;
				console::info("[shadow] watch stopped: %llu frame(s), %llu change(s) (%d logged)\n",
					frame_number, changes, logs);
			});

			command::add("mwx_shadowdump", dump);

			scheduler::loop(tick, scheduler::pipeline::main);
		}
	};
}

REGISTER_COMPONENT(shadow_watch::component)
