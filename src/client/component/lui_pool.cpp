#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"

#include "game/game.hpp"

#include <utils/hook.hpp>

// N36b (5 Dec 2026): the Create-a-Class "kick" after ~12 weapon picks - two LUI pools.
//
// 1. Animation states (game+0x265EC0 allocator): 0xB8-byte states in a static 4200-entry pool
//    (globals game+0x36658A0 base / +0x36658A8 free index / +0x36658B0 u16 head / +0x36658B2 u16
//    count). HMW's CacDetails rebuild keeps ~350 states per pick, so the pool filled at ~12 picks,
//    the GC retry failed and the LUI error reset the menu to the main menu (the user's kick).
// 2. Elements (game+0x2660B0 allocator, "Failed to allocate from element pool"): 0x188-byte
//    elements in a static 1700-entry pool (globals game+0x3724450 base / +0x3724458 free index /
//    +0x3724460 u16 head / +0x3724466 u16 count; +0x3724462 generation and +0x3724464 handle
//    offset stay the stock values). With the state pool raised, this is the next limit (~15 picks,
//    LUI_LuaCall_ConstructLUIElement).
//
// Both pools are initialised at startup (state init 0x43050, element init 0x430C0) and again by the
// LUI init/restart (0x26AD50, which sets both). The init functions are wrapped: the original runs,
// then the globals are pointed at a bigger pool allocated here once (never freed). Both run before
// any menu exists, so no live state is orphaned. The free/range/handle checks read the globals
// (N36b plan, from the decrypted menu dump F:\refs\binaries\runtime-dumps\...), so the swap is
// honoured everywhere. Sizes: 32,000 states (5.9 MB) and 6,800 elements (2.6 MB); the element
// handle encoding keeps handle offset (0) + count < 0xFFFF.
namespace lui_pool
{
	namespace
	{
		constexpr size_t state_count = 65000;
		constexpr size_t state_size = 0xB8;
		constexpr size_t state_stock = 0x1068;

		constexpr size_t element_count = 20000;
		constexpr size_t element_size = 0x188;
		constexpr size_t element_stock = 0x6A4;

		utils::hook::detour state_init_startup_hook;
		utils::hook::detour element_init_startup_hook;
		utils::hook::detour lui_init_hook;

		uint8_t* states = nullptr;
		uint16_t* state_freelist = nullptr;
		uint8_t* elements = nullptr;
		uint16_t* element_freelist = nullptr;

		void install_states()
		{
			if (states == nullptr)
			{
				states = static_cast<uint8_t*>(VirtualAlloc(nullptr, state_count * state_size,
					MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				state_freelist = static_cast<uint16_t*>(VirtualAlloc(nullptr,
					state_count * sizeof(uint16_t), MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				if (states == nullptr || state_freelist == nullptr)
				{
					console::error("mwx: LUI anim-state pool: VirtualAlloc failed\n");
					return;
				}
				console::info("mwx: LUI anim-state pool %u -> %u\n",
					static_cast<unsigned>(state_stock), static_cast<unsigned>(state_count));
			}
			// re-initialise like the stock init does on every LUI restart: zero the states and
			// refill the free list (the restart may leave stale state data; a reset of head/count
			// only would hand out stale states - N36b menu-smoke crash at hks_start)
			memset(states, 0, state_count * state_size);
			for (size_t i = 0; i < state_count; ++i)
			{
				state_freelist[i] = static_cast<uint16_t>(i + 1);
			}

			*reinterpret_cast<uint64_t*>(0x36658A0_b) = reinterpret_cast<uint64_t>(states);
			*reinterpret_cast<uint64_t*>(0x36658A8_b) = reinterpret_cast<uint64_t>(state_freelist);
			*reinterpret_cast<uint16_t*>(0x36658B0_b) = 0;
			*reinterpret_cast<uint16_t*>(0x36658B2_b) = static_cast<uint16_t>(state_count);
		}

		void install_elements()
		{
			// the element handle encoding: index = handle - u16[0x3724464], must stay < count and
			// handle values must stay < 0xFFFF (the handle offset and generation are stock values)
			if (elements == nullptr)
			{
				elements = static_cast<uint8_t*>(VirtualAlloc(nullptr, element_count * element_size,
					MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				element_freelist = static_cast<uint16_t*>(VirtualAlloc(nullptr,
					element_count * sizeof(uint16_t), MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
				if (elements == nullptr || element_freelist == nullptr)
				{
					console::error("mwx: LUI element pool: VirtualAlloc failed\n");
					return;
				}
				console::info("mwx: LUI element pool %u -> %u\n",
					static_cast<unsigned>(element_stock), static_cast<unsigned>(element_count));
			}
			// same as the stock init on a LUI restart: zero the elements and refill the free list
			memset(elements, 0, element_count * element_size);
			for (size_t i = 0; i < element_count; ++i)
			{
				element_freelist[i] = static_cast<uint16_t>(i + 1);
			}

			*reinterpret_cast<uint64_t*>(0x3724450_b) = reinterpret_cast<uint64_t>(elements);
			*reinterpret_cast<uint64_t*>(0x3724458_b) = reinterpret_cast<uint64_t>(element_freelist);
			*reinterpret_cast<uint16_t*>(0x3724460_b) = 0;
			*reinterpret_cast<uint16_t*>(0x3724466_b) = static_cast<uint16_t>(element_count);
		}

		void state_init_startup_stub()
		{
			state_init_startup_hook.invoke<void>();
			install_states();
		}

		void element_init_startup_stub()
		{
			element_init_startup_hook.invoke<void>();
			install_elements();
		}

		void lui_init_stub()
		{
			lui_init_hook.invoke<void>();
			install_states();
			install_elements();
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// 0x43050 = startup state init, 0x430C0 = startup element init, 0x26AD50 = LUI init
			// (both pools); 0x..._b is game base + RVA
			state_init_startup_hook.create(0x43050_b, state_init_startup_stub);
			element_init_startup_hook.create(0x430C0_b, element_init_startup_stub);
			lui_init_hook.create(0x26AD50_b, lui_init_stub);

			command::add("mwx_lui_pool", [](const command::params&)
			{
				const auto state_head = *reinterpret_cast<uint16_t*>(0x36658B0_b);
				const auto state_total = *reinterpret_cast<uint16_t*>(0x36658B2_b);
				const auto element_head = *reinterpret_cast<uint16_t*>(0x3724460_b);
				const auto element_total = *reinterpret_cast<uint16_t*>(0x3724466_b);
				console::info("mwx: LUI pools: anim states %u/%u, elements %u/%u\n",
					static_cast<unsigned>(state_head), static_cast<unsigned>(state_total),
					static_cast<unsigned>(element_head), static_cast<unsigned>(element_total));
			});
		}
	};
}

REGISTER_COMPONENT(lui_pool::component)

