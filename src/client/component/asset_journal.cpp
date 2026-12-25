#include <std_include.hpp>

#include "asset_journal.hpp"

namespace asset_journal
{
	namespace
	{
		struct entry
		{
			std::array<std::uint8_t, sizeof(void*)> first{};
			std::array<std::uint8_t, sizeof(void*)> last{};
			size_t size = 0;
			bool reference = false;
		};

		std::mutex mutex;
		std::unordered_map<void*, entry> entries;

		bool readable(const void* address, const size_t size)
		{
			MEMORY_BASIC_INFORMATION info{};
			if (!VirtualQuery(address, &info, sizeof(info)) || info.State != MEM_COMMIT
				|| (info.Protect & (PAGE_NOACCESS | PAGE_GUARD | PAGE_READONLY | PAGE_EXECUTE_READ)) != 0)
			{
				return false;
			}

			const auto end = reinterpret_cast<std::uintptr_t>(info.BaseAddress) + info.RegionSize;
			return reinterpret_cast<std::uintptr_t>(address) + size <= end;
		}
	}

	void write_bytes(void* address, const void* value, const size_t size, const bool reference)
	{
		std::lock_guard<std::mutex> lock(mutex);
		auto& place = entries[address];
		// a new place, or the memory was given to another asset since: what stands there now is the first value
		if (place.size != size || std::memcmp(address, place.last.data(), size) != 0)
		{
			place.size = size;
			std::memcpy(place.first.data(), address, size);
		}

		place.reference = reference;
		std::memcpy(place.last.data(), value, size);
		std::memcpy(address, value, size);
	}

	namespace
	{
		size_t take_back(const bool references_only)
		{
			std::lock_guard<std::mutex> lock(mutex);
			auto count = 0u;
			for (auto i = entries.begin(); i != entries.end();)
			{
				const auto& [address, place] = *i;
				if (references_only && !place.reference)
				{
					++i;
					continue;
				}

				if (readable(address, place.size) && std::memcmp(address, place.last.data(), place.size) == 0)
				{
					std::memcpy(address, place.first.data(), place.size);
					++count;
				}
				i = entries.erase(i);
			}
			return count;
		}
	}

	size_t undo()
	{
		return take_back(false);
	}

	size_t undo_references()
	{
		return take_back(true);
	}
}
