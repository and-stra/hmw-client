#pragma once

// MWX: the direct line between the two games of a splitscreen session (same PC, shared memory; the
// LAN query stays for map and mode). Player 1 owns the era, player 2 follows and reports. Both sides
// leave a time stamp from their main thread, so a game that hangs is seen as well as one that is gone.
// Rules: F:\hmw-workspace\tasks\SPLITSCREEN-CONCEPT.md
namespace splitscreen::link
{
	enum class guest_step
	{
		starting = 0, // nothing heard yet
		menu = 1,
		switching = 2, // loads the era of player 1
		ready = 3,     // same era as player 1, not in a match
		joining = 4,
		ingame = 5,
	};

	bool host_open(int host_port);
	void host_publish(const std::string& era);
	void host_close();

	bool guest_open(int host_port);
	std::string host_era();
	void guest_publish(guest_step step, const std::string& era);

	// host side; the age of player 2's last sign of life, -1 before the first one
	long long guest_age_ms();
	guest_step guest_state();
	std::string guest_era();
}
