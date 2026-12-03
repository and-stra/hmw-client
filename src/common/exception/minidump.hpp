#pragma once

#include "../utils/nt.hpp"

namespace exception
{
	std::string create_minidump(LPEXCEPTION_POINTERS exceptioninfo);

	// TOOLS-1 / DUMP-1: a dump of this process written straight to `path`. Used by the hang
	// watchdog, which runs on its own thread and must not hold the whole dump in memory.
	// The default set (data segments, thread info, indirectly referenced memory, handles) is
	// the diagnostic minimum and stays well under 1 GB; `full_memory` adds the whole address
	// space (MiniDumpWithFullMemory, 11.6 GB here) and is only used for `mwx_hang_dump 2`.
	// Returns false and leaves `path` absent on failure.
	bool create_hang_dump_file(const char* path, bool full_memory);
}
