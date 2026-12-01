#pragma once

#include "../utils/nt.hpp"

namespace exception
{
	std::string create_minidump(LPEXCEPTION_POINTERS exceptioninfo);

	// TOOLS-1: a full dump of this process (MiniDumpWithFullMemory) written straight to
	// `path`. Used by the hang watchdog, which runs on its own thread and must not hold
	// the whole dump in memory. Returns false and leaves `path` absent on failure.
	bool create_full_minidump_file(const char* path);
}
