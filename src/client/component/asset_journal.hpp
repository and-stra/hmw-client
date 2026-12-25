#pragma once

// Changes the client makes INSIDE loaded assets (a gun def's attachment list, a model pointer) - and how
// to take them back. An era switch unloads zones while others stay (era_zones.cpp): a def that stays and
// points into a zone that goes is a dangling pointer, and the engine walks every def at the next unload
// (crash at game+0x366863, 25 Dec: the second switch). So every such write goes through here, and all of
// them are undone before zones are freed; the patches run again after the load.
namespace asset_journal
{
	void write_bytes(void* address, const void* value, size_t size);

	template <typename T, typename V>
	void write(T& slot, V value)
	{
		static_assert(sizeof(T) <= sizeof(void*));
		const auto typed = static_cast<T>(value);
		write_bytes(&slot, &typed, sizeof(T));
	}

	// Every noted place gets its first value back - only where our value still stands: a map's own zones
	// come and go, and their memory may belong to something else by now. Returns how many were taken
	// back. Main pipeline, before zones are freed.
	size_t undo();
}
