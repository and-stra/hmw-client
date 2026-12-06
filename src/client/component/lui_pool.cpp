#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"

#include "game/game.hpp"

#include <utils/hook.hpp>

// N36b (5 Dec 2026): the Create-a-Class "kick" after ~12 weapon picks.
//
// The engine's LUI animation-state allocator (game+0x265EC0) hands out 0xB8-byte states from a
// static 4200-entry pool (0x1068, game+0x36658A0 base / +0x36658A8 free index / +0x36658B0 u16
// head / +0x36658B2 u16 count). When it is full it collects garbage 3x and retries once, then
// fails with "Failed to allocate from state pool" -> a Lua error inside animateToStateInC -> LUI
// resets to the main menu (the user's kick). HMW's CacDetails rebuild keeps ~350 states per pick
// (4200/12); the free/range checks read the globals, so a bigger pool installed in them is honoured
// everywhere (N36B-STATE-POOL-PLAN.md, from the decrypted menu dump).
//
// The pool is initialised twice with the same constants: the startup site (0x43050) and the LUI
// init/restart site (0x26AD50). Both are wrapped: the original runs, then the globals are pointed at
// a 32,000-state pool allocated here once (never freed). Both run before any menu exists, so no
// live state is orphaned. 32,000 < 0xFFFF (the free index is a u16).
namespace lui_pool
{
	namespace
	{
		constexpr size_t state_count = 32000;
		constexpr size_t state_size = 0xB8;
		constexpr size_t stock_count = 0x1068;

		utils::hook::detour startup_init_hook;
		utils::hook::detour lui_init_hook;

		uint8_t* states = nullptr;
		uint16_t* free_indices = nullptr;

		void install()
		{
			if (states == nullptr)
			{
				states = static_cast<uint8_t*>(VirtualAlloc(nullptr, state_count * state_size,
					MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				free_indices = static_cast<uint16_t*>(VirtualAlloc(nullptr,
					state_count * sizeof(uint16_t), MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				if (states == nullptr || free_indices == nullptr)
				{
					console::error("mwx: LUI anim-state pool: VirtualAlloc failed\n");
					return;
				}
				memset(states, 0, state_count * state_size);
				for (size_t i = 0; i < state_count; ++i)
				{
					free_indices[i] = static_cast<uint16_t>(i + 1);
				}
				console::info("mwx: LUI anim-state pool %u -> %u\n",
					static_cast<unsigned>(stock_count), static_cast<unsigned>(state_count));
			}

			*reinterpret_cast<uint64_t*>(0x36658A0_b) = reinterpret_cast<uint64_t>(states);
			*reinterpret_cast<uint64_t*>(0x36658A8_b) = reinterpret_cast<uint64_t>(free_indices);
			*reinterpret_cast<uint16_t*>(0x36658B0_b) = 0;
			*reinterpret_cast<uint16_t*>(0x36658B2_b) = static_cast<uint16_t>(state_count);
		}

		void startup_init_stub()
		{
			startup_init_hook.invoke<void>();
			install();
		}

		void lui_init_stub()
		{
			lui_init_hook.invoke<void>();
			install();
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// the globals are written through the module base; 0x..._b is game base + RVA
			startup_init_hook.create(0x43050_b, startup_init_stub);
			lui_init_hook.create(0x26AD50_b, lui_init_stub);

			// gate helper: print the live usage (head = used states, count = pool size)
			command::add("mwx_lui_pool", [](const command::params&)
			{
				const auto head = *reinterpret_cast<uint16_t*>(0x36658B0_b);
				const auto count = *reinterpret_cast<uint16_t*>(0x36658B2_b);
				console::info("mwx: LUI anim-state pool used %u of %u (head %u)\n",
					static_cast<unsigned>(head), static_cast<unsigned>(count),
					static_cast<unsigned>(head));
			});
		}
	};
}

REGISTER_COMPONENT(lui_pool::component)

