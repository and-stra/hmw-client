#pragma once

#include "game/game.hpp"

// MWX: local splitscreen. Two mwx.exe instances on one PC, one window each:
// player 1 hosts a normal private match (listen server), player 2 joins over
// loopback. Started from the main menu ("SPLITSCREEN"), which turns the running
// client into player 1 and starts player 2 with the same executable.
//
// Player 2 runs with its own working directory (GAME\mwx-ss\p2): the engine
// resolves players2, mwx-logs, minidumps and the crash marker relative to the
// current directory, so a directory of junctions to the game content gives
// player 2 a profile of her own without any file hook.
namespace splitscreen
{
	enum class role
	{
		none = 0,
		host = 1,
		guest = 2,
	};

	role get_role();
	bool is_active();
	int player();

	// host: split this window (layout "top" or "side") and start player 2
	bool start(const std::string& layout);
	// either side: leave splitscreen (host restores its window, guest quits)
	void stop();

	// guest: player 1's net_port (from -ss_peer)
	int peer_port();

	// guest: the rect from -ss_rect, if any
	bool has_rect();
	RECT get_rect();
}
