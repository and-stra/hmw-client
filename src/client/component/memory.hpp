#pragma once

namespace memory
{
	constexpr auto custom_script_mem_size = 0x1000000ui64;

	// free commit plus what a system-managed page file can still grow by, in GB
	double commit_headroom_gb();
}
