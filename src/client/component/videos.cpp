#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"

#include <utils/flags.hpp>

// 7 Dec: the engine opens videos only from <game>\raw\video (then raw\<lang>\video) and never from
// zone\, where this install keeps its .bik files. Every menu video (the main menu smoke, the CAC
// load fx, the map load videos) then failed to open and finished at once: a black main menu.
// Hard-link the zone .bik files into raw\video at startup (same volume: no disk space, no copy).
//
// 8 Dec (PT-FIX item 1): only the videos our own UI asks for. HMW's install keeps its .bik files in
// zone\ and its client never links them, so stock HMW plays no video anywhere - linking all of them
// made the stock UI's own backgrounds play, and Create-a-Class showed MWR's armory background video
// instead of HMW's still screen (user: "In CAC the intro video of mwr plays, why? I dont want this").
// The main menu keeps its grey smoke: data\mwx\ui_scripts\menu_bg starts it itself with
// Engine.PlayMenuVideo("h1_menu_background_vignette"). A new video is added here only when an MWX
// script (or a deliberate HMW screen) asks for it by name; everything else stays as in stock HMW.
namespace videos
{
	namespace
	{
		const char* wanted_videos[] =
		{
			"h1_menu_background_vignette.bik", // data\mwx\ui_scripts\menu_bg (main menu smoke)
		};

		bool is_wanted(const std::filesystem::path& file)
		{
			for (const auto* name : wanted_videos)
			{
				if (file.filename() == name)
				{
					return true;
				}
			}

			return false;
		}

		void link_zone_videos()
		{
			std::error_code ec;
			const auto base = std::filesystem::current_path(ec);
			if (ec)
			{
				return;
			}

			const auto zone = base / "zone";
			const auto target = base / "raw" / "video";
			if (!std::filesystem::is_directory(zone, ec))
			{
				return;
			}
			std::filesystem::create_directories(target, ec);

			auto linked = 0, failed = 0, skipped = 0;
			for (const auto& entry : std::filesystem::directory_iterator(zone, ec))
			{
				if (!entry.is_regular_file(ec) || entry.path().extension() != ".bik")
				{
					continue;
				}

				if (!is_wanted(entry.path()))
				{
					++skipped;
					continue;
				}

				const auto link = target / entry.path().filename();
				if (std::filesystem::exists(link, ec))
				{
					continue;
				}

				if (CreateHardLinkW(link.wstring().data(), entry.path().wstring().data(), nullptr))
				{
					++linked;
				}
				else
				{
					++failed;
				}
			}

			if (linked || failed)
			{
				console::info("[videos] raw\\video: %i video(s) linked from zone, %i failed, %i not used\n",
					linked, failed, skipped);
			}
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			link_zone_videos();
		}
	};
}

REGISTER_COMPONENT(videos::component)
