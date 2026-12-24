#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "console.hpp"

#include <utils/hook.hpp>

// CLEAN-NIGHT (24 Dec 2026): "dobj for xmodel '(null)' has more than 1024 blend shape weights" a second
// after a map change (mp_crash -> mp_terminal, every time; also the user's session of 23 Dec).
//
// When zones go away (0x39AC20, after DB_UnloadXZones) the engine rebuilds every DObj from a saved form:
// 0x4E9D30 walks the client and the server handle tables and calls 0x5C5000 for each. The saved form has
// the model list at +0x80, the model count at +0x90 and entity + 1 at +0x92.
//
// Measured on mp_terminal: about 60 DObjs, all fine but one: the SERVER DObj of a prop (entity 92,
// ma_flatscreen_tv_wallmount_01; entity 66 in gun mode). The pointer in its model list is garbage: it lies
// 0x159 bytes inside an unrelated XModel entry (fx_wood_splinter02), so the right model cannot be read back.
// The engine takes it for a model and stops the game.
//
// Such a DObj is left in its saved form. It is the server's copy (traces and tags of that one prop); the
// client draws the prop from its own DObj. OPEN: what overwrites the list (the write was not caught).
namespace dobj_guard
{
	namespace
	{
		utils::hook::detour restore_dobj_hook;

		constexpr auto max_models = 64u;

		bool is_model(const game::XModel* model)
		{
			// a pool starts with its free list head (8 bytes), the entries follow
			const auto pool = reinterpret_cast<std::uintptr_t>(game::g_assetPool[game::ASSET_TYPE_XMODEL])
				+ sizeof(void*);
			const auto size = static_cast<std::uintptr_t>(game::DB_GetXAssetTypeSize(game::ASSET_TYPE_XMODEL));
			const auto count = static_cast<std::uintptr_t>(game::g_poolSize[game::ASSET_TYPE_XMODEL]);
			const auto address = reinterpret_cast<std::uintptr_t>(model);
			return address >= pool && address < pool + size * count && (address - pool) % size == 0;
		}

		bool models_valid(const char* dobj)
		{
			__try
			{
				const auto count = *reinterpret_cast<const unsigned short*>(dobj + 0x90);
				const auto* const* models = *reinterpret_cast<const game::XModel* const* const*>(dobj + 0x80);
				if (count == 0 || !models)
				{
					return true; // nothing to check, the engine handles it
				}

				for (auto i = 0u; i < count && i < max_models; ++i)
				{
					if (!is_model(models[i]))
					{
						console::warn("[dobj] entity %d: model %u of %u is no model (%p), object left out\n",
							*reinterpret_cast<const unsigned short*>(dobj + 0x92) - 1, i, count,
							static_cast<const void*>(models[i]));
						return false;
					}
				}

				return true;
			}
			__except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION
				? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH)
			{
				return false;
			}
		}

		void restore_dobj_stub(char* dobj)
		{
			if (models_valid(dobj))
			{
				restore_dobj_hook.invoke<void>(dobj);
			}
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

			restore_dobj_hook.create(0x5C5000_b, restore_dobj_stub);
		}
	};
}

REGISTER_COMPONENT(dobj_guard::component)
