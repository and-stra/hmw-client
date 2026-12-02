#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "images.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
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

		// STAB-9 (2 Dec 2026): no D3D hook any more. STALL-1B hooked d3d11's CreateTexture2D to
		// create images with NULL pixels empty. Those came from broken zone dumps (N9: a missing
		// pak); x64-zt now refuses such a dump/build. A zone that still has one is logged here
		// by name, once per image, from the game-code load hook below.
		std::mutex logged_texture_mutex;
		std::unordered_set<std::string> logged_null_textures;

		void log_null_pixels(const game::GfxImage* image)
		{
			if (!image || reinterpret_cast<std::uintptr_t>(image->pixelData) >= 0x10000)
			{
				return;
			}

			const std::string name = image->name ? image->name : "?";
			{
				std::lock_guard _(logged_texture_mutex);
				if (!logged_null_textures.insert(name).second)
				{
					return;
				}
			}

			const auto zone = fastfiles::get_current_fastfile();
			console::error("[images] %s (zone %s): no pixel data - the zone is broken, rebuild it\n",
				name.data(), zone.data());
			load_timing::log_line(utils::string::va("[images] %s (zone %s): no pixel data - the zone is broken",
				name.data(), zone.data()));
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
			log_null_pixels(image);

			if (load_timing::trace_enabled())
			{
				load_timing::trace(
					"load   zone=%s img=%s pixelData=%p nullbase=%d streamed=%d flags=0x%02x len1=%u len2=%u %ux%u levels=%d",
					fastfiles::get_current_fastfile().c_str(), image && image->name ? image->name : "?",
					image ? image->pixelData : nullptr,
					image && reinterpret_cast<std::uintptr_t>(image->pixelData) < 0x10000 ? 1 : 0,
					image ? static_cast<int>(image->streamed) : -1,
					image ? static_cast<int>(image->flags) : -1,
					image ? image->dataLen1 : 0, image ? image->dataLen2 : 0,
					image ? image->width : 0, image ? image->height : 0,
					image ? static_cast<int>(image->levelCount) : -1);
			}

			try
			{
				if (load_custom_texture(image))
				{
					return;
				}
			}
			catch (std::exception& e)
			{
				console::error("Failed to load image %s: %s\n", image->name, e.what());
			}

			load_texture_hook.invoke<void>(a1, image);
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
			const auto* command_line = GetCommandLineW();

			// N9-2: per-image trace of the DB image load and CreateTexture2D (zone, thread,
			// pixel pointer, sizes, stream flags). The command line wins over the default.
			auto image_trace = false;
			if (command_line && std::wstring_view(command_line).find(L"mwx_image_trace 1") !=
				std::wstring_view::npos)
			{
				image_trace = true;
			}
			dvars::register_bool("mwx_image_trace", image_trace, game::DVAR_FLAG_NONE,
				"Trace every image load and texture creation to mwx-logs\\image_trace.log");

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
