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

#include <DirectXPackedVector.h>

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

		// The black places on the ported maps (Vortex barn, Lookout, Gulch, Quarry, Estate; 25 Dec 2026).
		//
		// A world surface is lit from the two halves A and B of the secondary lightmap; the direction of
		// B's light sits in their alpha channels. H1 (lmo_sm_*.hlsl) and MW3 (its ps_3_0 in mp_six_ss.ff)
		// read them differently, with z = the normal's z:
		//   H1:  A.rgb + B.rgb * saturate(dot(normal, dir)),  dir = (A.a, B.a, sqrt(1 - x*x - y*y)), signed floats
		//   MW3: (A.rgb * z + B.rgb * saturate(dot(normal, dir)))^2,  dir = normalize(A.a * 4.08 - 2.08,
		//        B.a * 4.0645 - 2.0645, 1), 8 bits
		// The converters copy MW3's bytes. "Straight on" (about 129) arrives in H1 as 0.5/0.5, and wherever
		// the light comes in at an angle x*x + y*y reaches 1, dir.z is 0 and the surface turns black.
		// Rewritten at load it holds for every port without a zone rebuild (HMW's map zones stay untouched).
		//   1 = the directions only: colour and strength stay as the converter left them
		//   2 = MW3's sum as well (A*A and 2*A*B + B*B*z, equal to MW3 for a flat normal), 8-bit maps only
		game::dvar_t* lightmap_fix = nullptr;

		// 0 = leave it, 4 = 8 bits per channel, 8 = half floats that still carry the unsigned alpha
		// (HMW converted some of its MW2 maps, e.g. Estate, to the right format but not the values)
		unsigned int get_ported_lightmap_size(const unsigned char* pixels, const game::GfxImage* image)
		{
			if (!image || !image->name || image->streamed || image->levelCount != 1 ||
				reinterpret_cast<std::uintptr_t>(pixels) < 0x10000)
			{
				return 0;
			}

			const std::string_view name = image->name;
			if (!name.starts_with("*lightmap") || !name.ends_with("_secondary"))
			{
				return 0;
			}

			const auto count = static_cast<unsigned int>(image->width) * image->height;
			if (image->imageFormat == DXGI_FORMAT_R8G8B8A8_UNORM_SRGB || image->imageFormat == DXGI_FORMAT_R8G8B8A8_UNORM)
			{
				return image->dataLen1 == count * 4 ? 4 : 0;
			}

			if (image->imageFormat != DXGI_FORMAT_R16G16B16A16_FLOAT || image->dataLen1 != count * 8)
			{
				return 0;
			}

			// a real H1 lightmap has light from both sides, so some alpha is negative
			const auto* values = reinterpret_cast<const std::uint16_t*>(pixels);
			auto tilted = false;
			for (auto i = 0u; i < count; ++i)
			{
				const auto alpha = values[i * 4 + 3];
				if (alpha > 0x8000)
				{
					return 0;
				}

				tilted |= alpha != 0;
			}

			return tilted ? 8 : 0;
		}

		// Load_Texture(unsigned char** pixels, GfxImage* image): the pixels come through the first argument
		void load_ported_lightmap(unsigned char** load_def, game::GfxImage* image, const unsigned int texel_size)
		{
			using namespace DirectX::PackedVector;

			static const auto srgb_to_linear = []
			{
				std::array<float, 256> result{};
				for (auto i = 0; i < 256; ++i)
				{
					const auto value = static_cast<float>(i) / 255.0f;
					result[i] = value <= 0.04045f ? value / 12.92f : std::pow((value + 0.055f) / 1.055f, 2.4f);
				}
				return result;
			}();

			auto* const source = *load_def;
			const auto channels = static_cast<unsigned int>(image->width) * image->height * 4;
			const auto half = channels / 2;
			const auto srgb = image->imageFormat == DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
			const auto full = texel_size == 4 && lightmap_fix->current.integer >= 2;
			const auto* const halves = reinterpret_cast<const std::uint16_t*>(source);

			std::vector<std::uint16_t> pixels(channels);
			for (auto i = 0u; i < half; i += 4)
			{
				const auto stored = [&](const unsigned int index)
				{
					return texel_size == 4 ? static_cast<float>(source[index]) / 255.0f : XMConvertHalfToFloat(halves[index]);
				};

				const auto x = stored(i + 3) * 4.08f - 2.08f;
				const auto y = stored(half + i + 3) * 4.06451607f - 2.06451607f;
				const auto z = 1.0f / std::sqrt(x * x + y * y + 1.0f);
				pixels[i + 3] = XMConvertFloatToHalf(x * z);
				pixels[half + i + 3] = XMConvertFloatToHalf(y * z);

				for (auto channel = i; channel < i + 3; ++channel)
				{
					if (texel_size != 4)
					{
						pixels[channel] = halves[channel];
						pixels[half + channel] = halves[half + channel];
						continue;
					}

					auto a = srgb ? srgb_to_linear[source[channel]] : stored(channel);
					auto b = srgb ? srgb_to_linear[source[half + channel]] : stored(half + channel);
					if (full)
					{
						const auto first = stored(channel);
						const auto second = stored(half + channel);
						a = first * first;
						b = 2.0f * first * second + second * second * z;
					}

					pixels[channel] = XMConvertFloatToHalf(a);
					pixels[half + channel] = XMConvertFloatToHalf(b);
				}
			}

			image->imageFormat = DXGI_FORMAT_R16G16B16A16_FLOAT;
			image->dataLen2 = image->dataLen2 / texel_size * 8;
			image->dataLen1 = channels * 2;
			*load_def = reinterpret_cast<unsigned char*>(pixels.data());
			load_texture_hook.invoke<void>(load_def, image);

			// the loader has copied the pixels into the texture; the zone keeps its own block
			if (*load_def == reinterpret_cast<unsigned char*>(pixels.data()))
			{
				*load_def = source;
			}

			console::info("[images] %s (zone %s): ported lightmap (%u bytes per texel), light directions converted\n",
				image->name, fastfiles::get_current_fastfile().data(), texel_size);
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

			if (lightmap_fix && lightmap_fix->current.integer > 0 && a1)
			{
				auto** const load_def = static_cast<unsigned char**>(a1);
				if (const auto texel_size = get_ported_lightmap_size(*load_def, image))
				{
					load_ported_lightmap(load_def, image, texel_size);
					return;
				}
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

			lightmap_fix = dvars::register_int("mwx_lightmap_fix", 1, 0, 2, game::DVAR_FLAG_NONE,
				"Ported (IW4/IW5) lightmaps at map load: 0 = as converted, 1 = light directions in H1's format, 2 = MW3's light sum as well");

			setup_texture_hook.create(0xA4AA0_b, setup_texture_stub);
			load_texture_hook.create(0x6829C0_b, load_texture_stub);
		}
	};
}

REGISTER_COMPONENT(images::component)
