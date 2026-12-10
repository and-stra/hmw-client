#pragma once

#include <string>

// PT-FIX-3 item 4: per-zone configstring range usage, logged by load_timing so a hung map load
// can be compared with a map that loads.
namespace configstrings
{
	std::string snapshot();
}
