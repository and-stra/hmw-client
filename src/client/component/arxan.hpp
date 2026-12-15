#pragma once

namespace arxan
{
	// CLEAN-STATE C1: writes the integrity check sites seen so far to load_times.log.
	void flush_integrity_sites();

	// CLEAN-STATE C1: called first by the first-chance handler; true = the zone-init trap was
	// recovered (context restored to the init's entry snapshot), continue execution.
	bool try_recover_zone_init(LPEXCEPTION_POINTERS info);
}
