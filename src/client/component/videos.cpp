#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"

#include <utils/flags.hpp>

// 7 Dec: the engine opens videos only from <game>\raw\video (then raw\<lang>\video) and never from
// zone\, where this install keeps its .bik files. Every menu video (the main menu smoke, the CAC
// load fx, the map load videos) then failed to open and finished at once: a black main menu.
// Hard-link each zone\*.bik into raw\video at startup (same volume: no disk space, no copy).
namespace videos
{
	namespace
	{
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

			auto linked = 0, failed = 0;
			for (const auto& entry : std::filesystem::directory_iterator(zone, ec))
			{
				if (!entry.is_regular_file(ec) || entry.path().extension() != ".bik")
				{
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
				console::info("[videos] raw\video: %i video(s) linked from zone, %i failed\n", linked, failed);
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
