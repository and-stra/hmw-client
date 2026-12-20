#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "splitscreen.hpp"
#include "console.hpp"

#include "game/game.hpp"

#include "gsc/script_extension.hpp"
#include "gsc/script_loading.hpp"

// MWX splitscreen, host side: what the server sends to player 2 (kept out of splitscreen.cpp,
// whose Win32 code needs TRUE/FALSE that the GSC headers undefine).
namespace splitscreen_sound
{
	namespace
	{
		// S18 (21 Dec): both games play through the same speakers. The host's server sends the
		// leader dialog ("care package inbound", "enemy UAV") to every player with
		// playlocalannouncersound, so on the same team player 1's and player 2's game both play the
		// same line a few milliseconds apart: doubled, with a metallic comb-filter sound. On the
		// host, skip the call for player 2 (the client that joined over 127.0.0.1) while it is on
		// player 1's team in a team mode; opposite teams hear their own team's lines, and free-for-
		// all keeps everyone's lines (they are personal there).
		bool is_guest_client(const game::client_t& client)
		{
			const auto& address = client.header.remoteAddress;
			return address.type == game::NA_IP && address.ip[0] == 127 && address.ip[1] == 0
				&& address.ip[2] == 0 && address.ip[3] == 1;
		}

		bool skip_guest_announcer(const game::scr_entref_t ref)
		{
			if (splitscreen::get_role() != splitscreen::role::host || ref.classnum != 0)
			{
				return false;
			}

			const auto* clients = *game::svs_clients;
			const auto max = std::min(*game::svs_numclients, 32);
			if (!clients || ref.entnum >= static_cast<unsigned int>(max))
			{
				return false;
			}

			const auto& target = clients[ref.entnum];
			if (target.header.state < 1 || !is_guest_client(target) || !target.gentity || !target.gentity->client)
			{
				return false;
			}

			const auto guest_team = target.gentity->client->team;
			if (guest_team != game::TEAM_AXIS && guest_team != game::TEAM_ALLIES)
			{
				return false;
			}

			for (auto i = 0; i < max; ++i)
			{
				const auto& client = clients[i];
				if (client.header.state >= 1 && client.header.remoteAddress.type == game::NA_LOOPBACK
					&& client.gentity && client.gentity->client)
				{
					const auto skip = client.gentity->client->team == guest_team;
					static auto last = -1; // log each change of the decision
					if (last != static_cast<int>(skip))
					{
						last = static_cast<int>(skip);
						console::info("[ss] announcer for player 2 (client %u, team %d): %s\n", ref.entnum,
							guest_team, skip ? "skipped, same team as player 1" : "played, other team");
					}
					return skip;
				}
			}

			return false;
		}
	}


	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (game::environment::is_dedi())
			{
				return;
			}

			gsc::on_context_ready([]
			{
				gsc::method::add_filter("playlocalannouncersound", skip_guest_announcer);
			});
		}
	};
}

REGISTER_COMPONENT(splitscreen_sound::component)
