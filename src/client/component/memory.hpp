#pragma once

namespace memory
{
	constexpr auto custom_script_mem_size = 0x1000000ui64;

	// free commit plus what a system-managed page file can still grow by, in GB
	double commit_headroom_gb();

	// v25: one line about the script pools (sizes, allocation tops, where our chunk starts) - the
	// 3 byte GSC far-call offset is the limit, see REPLY-CRASH-10
	void log_script_memory(const char* when);

	// every entry of the engine's two zone memory stacks (name, position), for the era switch
	void log_zone_memory(const char* when);
}
