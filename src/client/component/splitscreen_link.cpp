#include <std_include.hpp>
#include "splitscreen_link.hpp"

#include <utils/string.hpp>

namespace splitscreen::link
{
	namespace
	{
		constexpr std::uint32_t magic = 0x4D575832; // "MWX2"

		struct shared
		{
			std::uint32_t magic;
			std::atomic<std::uint64_t> host_beat;
			std::atomic<std::uint64_t> guest_beat;
			std::atomic<int> guest_step;
			char host_era[16];
			char guest_era[16];
		};

		static_assert(std::atomic<std::uint64_t>::is_always_lock_free);

		HANDLE mapping = nullptr;
		shared* view = nullptr;

		// short names only: a torn read of a few letters is no era and is ignored by era::valid
		void put(char (&target)[16], const std::string& value)
		{
			strncpy_s(target, value.data(), _TRUNCATE);
		}

		std::string get(const char (&source)[16])
		{
			return {source, strnlen(source, sizeof(source))};
		}

		std::string mapping_name(const int host_port)
		{
			return utils::string::va("Local\\mwx_splitscreen_%i", host_port);
		}

		void close()
		{
			if (view)
			{
				UnmapViewOfFile(view);
				view = nullptr;
			}
			if (mapping)
			{
				CloseHandle(mapping);
				mapping = nullptr;
			}
		}

		bool map_view()
		{
			view = mapping ? static_cast<shared*>(MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(shared))) : nullptr;
			if (!view)
			{
				close();
			}
			return view != nullptr;
		}
	}

	bool host_open(const int host_port)
	{
		close();
		mapping = CreateFileMappingA(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0, sizeof(shared),
			mapping_name(host_port).data());
		if (!map_view())
		{
			return false;
		}

		// a player 2 of before may still hold the old mapping: start from nothing
		view->guest_beat = 0;
		view->guest_step = 0;
		put(view->host_era, "");
		put(view->guest_era, "");
		view->host_beat = GetTickCount64();
		view->magic = magic;
		return true;
	}

	void host_publish(const std::string& era)
	{
		if (view)
		{
			put(view->host_era, era);
			view->host_beat = GetTickCount64();
		}
	}

	void host_close()
	{
		close();
	}

	bool guest_open(const int host_port)
	{
		close();
		mapping = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, mapping_name(host_port).data());
		if (map_view() && view->magic != magic)
		{
			close();
		}
		return view != nullptr;
	}

	std::string host_era()
	{
		return view ? get(view->host_era) : std::string{};
	}

	void guest_publish(const guest_step step, const std::string& era)
	{
		if (view)
		{
			put(view->guest_era, era);
			view->guest_step = static_cast<int>(step);
			view->guest_beat = GetTickCount64();
		}
	}

	long long guest_age_ms()
	{
		const auto beat = view ? view->guest_beat.load() : 0;
		return beat ? static_cast<long long>(GetTickCount64() - beat) : -1;
	}

	guest_step guest_state()
	{
		return view ? static_cast<guest_step>(view->guest_step.load()) : guest_step::starting;
	}

	std::string guest_era()
	{
		return view ? get(view->guest_era) : std::string{};
	}
}
