#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "images.hpp"
#include "console.hpp"
#include "filesystem.hpp"
#include "load_timing.hpp"

#include "game/game.hpp"
#include "game/dvars.hpp"

#include <utils/hook.hpp>
#include <utils/string.hpp>
#include <utils/image.hpp>
#include <utils/io.hpp>
#include <utils/concurrency.hpp>

namespace images
{
	namespace
	{
		utils::hook::detour load_texture_hook;
		utils::hook::detour setup_texture_hook;
		utils::concurrency::container<std::unordered_map<std::string, std::string>> overriden_textures;

		// STALL-1B: the zone loader can hand CreateTexture2D an image whose pixel pointer is
		// NULL (E_INVALIDARG), the game then calls Sys_Error -> a MessageBox on the Stream
		// thread that nobody clicks, and the main thread waits on the DB lock ("the stall").
		// Remember the image being loaded (the load and the CreateTexture2D call are on the
		// same thread) and create such a texture without initial data; the streamer fills the
		// mips later.
		thread_local game::GfxImage* loading_image = nullptr;
		utils::hook::detour create_texture2d_hook;
		std::atomic_bool create_texture2d_installed{false};
		std::mutex logged_texture_mutex;
		std::unordered_set<std::string> logged_null_textures;

		bool null_texture_fix_enabled()
		{
			const auto* dvar = game::Dvar_FindVar("mwx_null_texture_fix");
			return !dvar || dvar->current.enabled;
		}

		HRESULT create_texture2d_stub(ID3D11Device* device, const D3D11_TEXTURE2D_DESC* desc,
			const D3D11_SUBRESOURCE_DATA* initial_data, ID3D11Texture2D** texture)
		{
			if (initial_data && null_texture_fix_enabled() &&
				reinterpret_cast<std::uintptr_t>(initial_data[0].pSysMem) < 0x10000)
			{
				const auto name = loading_image && loading_image->name
					? std::string(loading_image->name) : std::string("?");
				{
					std::lock_guard _guard(logged_texture_mutex);
					if (logged_null_textures.insert(name).second)
					{
						console::error("[images] %s: NULL pixel data, created empty (hr was 0x%08X)\n",
							name.data(), 0x80070057u);
						load_timing::log_line(utils::string::va(
							"[images] %s: NULL pixel data, created empty", name.data()));
					}
				}

				return create_texture2d_hook.invoke<HRESULT>(device, desc, nullptr, texture);
			}

			return create_texture2d_hook.invoke<HRESULT>(device, desc, initial_data, texture);
		}

		void install_create_texture2d_hook()
		{
			if (create_texture2d_installed)
			{
				return;
			}

			auto* device = *game::d3d11_device;
			if (!device)
			{
				return;
			}

			// ID3D11Device vtable: 0-2 IUnknown, 3 CreateBuffer, 4 CreateTexture1D, 5 CreateTexture2D
			auto* vtable = *reinterpret_cast<void***>(device);
			create_texture2d_hook.create(vtable[5], create_texture2d_stub);
			create_texture2d_installed = true;
		}

		std::optional<std::string> load_image(game::GfxImage* image)
		{
			std::string data{};
			overriden_textures.access([&](const std::unordered_map<std::string, std::string>& textures)
			{
				if (const auto i = textures.find(image->name); i != textures.end())
				{
					data = i->second;
				}
			});

			if (data.empty() && !filesystem::read_file(utils::string::va("images/%s.png", image->name), &data))
			{
				return {};
			}

			return {std::move(data)};
		}

		std::optional<utils::image> load_raw_image_from_file(game::GfxImage* image)
		{
			const auto image_file = load_image(image);
			if (!image_file)
			{
				return {};
			}

			return utils::image(*image_file);
		}

		bool load_custom_texture(game::GfxImage* image)
		{
			auto raw_image = load_raw_image_from_file(image);
			if (!raw_image)
			{
				return false;
			}

			image->mapType = game::MAPTYPE_2D;
			image->semantic = 2;
			image->category = 3;
			image->flags = 0;

			D3D11_SUBRESOURCE_DATA data{};
			data.SysMemPitch = raw_image->get_width() * 4;
			data.SysMemSlicePitch = data.SysMemPitch * raw_image->get_height();
			data.pSysMem = raw_image->get_buffer();

			game::Image_Setup(image, raw_image->get_width(), raw_image->get_height(), image->depth, image->numElements,
				image->mapType, DXGI_FORMAT_R8G8B8A8_UNORM, image->name, &data);

			return true;
		}

		void load_texture_stub(void* a1, game::GfxImage* image)
		{
			install_create_texture2d_hook();
			loading_image = image;

			try
			{
				if (load_custom_texture(image))
				{
					loading_image = nullptr;
					return;
				}
			}
			catch (std::exception& e)
			{
				console::error("Failed to load image %s: %s\n", image->name, e.what());
			}

			load_texture_hook.invoke<void>(a1, image);
			loading_image = nullptr;
		}

		int setup_texture_stub(game::GfxImage* image, void* a2, void* a3)
		{
			auto image_name = image->name;
			auto is_motd_image = !strcmp(image_name, "motd_image");
			if (is_motd_image) console::debug("%s %d", image_name, is_motd_image);
			if (*(int*)&image->picmip == -1)
			{
				return 0;
			}

			return setup_texture_hook.invoke<bool>(image, a2, a3);
		}
	}

	void override_texture(std::string name, std::string data)
	{
		overriden_textures.access([&](std::unordered_map<std::string, std::string>& textures)
		{
			textures[std::move(name)] = std::move(data);
		});
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// STALL-1B: 1 = create a texture with NULL pixel data empty instead of failing.
			// The command line wins: `+set mwx_null_texture_fix 0` runs before post_unpack and
			// would otherwise be overwritten by this registration.
			auto null_fix = true;
			const auto* command_line = GetCommandLineW();
			if (command_line && std::wstring_view(command_line).find(L"mwx_null_texture_fix 0") !=
				std::wstring_view::npos)
			{
				null_fix = false;
			}
			dvars::register_bool("mwx_null_texture_fix", null_fix, game::DVAR_FLAG_NONE,
				"Create streamed textures whose pixel data is NULL empty instead of a fatal error");

			if (game::environment::is_dedi())
			{
				return;
			}

			setup_texture_hook.create(0xA4AA0_b, setup_texture_stub);
			load_texture_hook.create(0x6829C0_b, load_texture_stub);
		}
	};
}

REGISTER_COMPONENT(images::component)
