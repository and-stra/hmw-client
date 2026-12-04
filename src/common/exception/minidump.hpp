#pragma once

#include "../utils/nt.hpp"

namespace exception
{
	std::string create_minidump(LPEXCEPTION_POINTERS exceptioninfo);

	// QUEUE-19 12d arm D: one diagnostic dump for the first STAB-16 first-chance, without the whole
	// address space. MiniDumpWithDataSegs + IndirectlyReferencedMemory, plus a callback that keeps
	// the game module's image range (the Arxan guard table and the hashed code) and 64 KB around
	// every register value. A few hundred MB at most; `path` is written with CREATE_NEW semantics.
	bool create_stab16_dump(const char* path, LPEXCEPTION_POINTERS exceptioninfo, std::uintptr_t image_begin, std::uintptr_t image_end);

	// TOOLS-1 / DUMP-1: a dump of this process written straight to `path`. Used by the hang
	// watchdog, which runs on its own thread and must not hold the whole dump in memory.
	// The default set (data segments, thread info, indirectly referenced memory, handles) is
	// the diagnostic minimum and stays well under 1 GB; `full_memory` adds the whole address
	// space (MiniDumpWithFullMemory, 11.6 GB here) and is only used for `mwx_hang_dump 2`.
	// Returns false and leaves `path` absent on failure.
	bool create_hang_dump_file(const char* path, bool full_memory);
}
