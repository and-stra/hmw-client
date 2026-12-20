#include <std_include.hpp>
#include "loader/component_loader.hpp"
#include "game/game.hpp"
#include "game/dvars.hpp"

#include "party.hpp"
#include "console.hpp"
#include "load_timing.hpp"

#include <utils/hook.hpp>
#include <utils/string.hpp>

namespace logger
{
	namespace
	{
		utils::hook::detour com_error_hook;

		game::dvar_t* logger_dev = nullptr;

		void print_error(const char* msg, ...)
		{
			char buffer[2048]{};
			va_list ap;

			va_start(ap, msg);
			vsnprintf_s(buffer, _TRUNCATE, msg, ap);
			va_end(ap);

			console::error("%s", buffer);
		}

		void print_com_error(int, const char* msg, ...)
		{
			char buffer[2048]{};
			va_list ap;

			va_start(ap, msg);
			vsnprintf_s(buffer, _TRUNCATE, msg, ap);
			va_end(ap);

			console::error("%s", buffer);
		}

		void com_error_stub(const int error, const char* msg, ...)
		{
			char buffer[2048];

			{
				va_list ap;
				va_start(ap, msg);

				vsnprintf_s(buffer, sizeof(buffer), _TRUNCATE, msg, ap);

				va_end(ap);

				console::error("Error: %s\n", buffer);
			}

			party::clear_sv_motd(); // clear sv_motd on error if it exists

			// PT-FIX-3 item 1: in test mode a fatal error *during a load* must not open the modal
			// EXIT box - an unattended run then waits forever (mp_seoul2's configstring
			// overflow). Log it, write the diagnostic dump, exit.
			const auto* test_dvar = game::Dvar_FindVar("mwx_test_mode");
			const auto test_mode = test_dvar && test_dvar->current.enabled;
			if (test_mode && (error == game::ERR_FATAL || load_timing::is_loading()))
			{
				load_timing::log_line(std::string("[com_error] ") + buffer);
				load_timing::write_diagnostic_dump(std::string("Com_Error: ") + buffer);
				TerminateProcess(GetCurrentProcess(), 1);
			}

			com_error_hook.invoke<void>(error, "%s", buffer);
		}

		void print_warning(const char* msg, ...)
		{
			char buffer[2048]{};
			va_list ap;

			va_start(ap, msg);
			vsnprintf_s(buffer, _TRUNCATE, msg, ap);
			va_end(ap);

			console::warn("%s", buffer);
		}

		void print(const char* msg, ...)
		{
			char buffer[2048]{};
			va_list ap;

			va_start(ap, msg);
			vsnprintf_s(buffer, _TRUNCATE, msg, ap);
			va_end(ap);

			console::info("%s", buffer);
		}

		void print_dev(const char* msg, ...)
		{
			if (!logger_dev->current.enabled)
			{
				return;
			}

			char buffer[2048]{};
			va_list ap;

			va_start(ap, msg);
			vsnprintf_s(buffer, _TRUNCATE, msg, ap);
			va_end(ap);

			console::info("%s", buffer);
		}

	}

	namespace
	{
		// START-CRASH (20 Dec 2026): the error stub 0x27E210 is only 3 bytes long (`ret 0`). A 5-byte jump on it
		// overwrote the first two bytes of the Arxan chunk at 0x27E213 (mov [rsp+10h],rdx; pop rbx; pop rdx; ret).
		// About 5 % of the starts run that chunk and jumped to garbage; the leftover bytes were part of the jump
		// distance, so the symptom changed with every build (0x3BF36AE2, 0xC0000096 at 0x27E213). So the callers
		// are redirected and the stub stays untouched.
		void redirect_lua_errors()
		{
			const size_t callers[] =
			{
				0x2663F9_b, 0x266405_b, 0x26640D_b, 0x266419_b, 0x266A22_b, 0x266A2E_b, 0x266A36_b,
				0x266A42_b, 0x26C0A5_b, 0x26C0B1_b, 0x26C0B9_b, 0x26C0C5_b, 0x26CDBD_b, 0x26CDD1_b,
				0x26D884_b, 0x26D88C_b, 0x26D898_b, 0x26D963_b, 0x26D98A_b, 0x26FBB2_b, 0x26FD60_b,
			};

			const size_t stub = 0x27E210_b;
			auto redirected = 0;
			for (const auto caller : callers)
			{
				const auto* code = reinterpret_cast<const std::uint8_t*>(caller);
				std::int32_t distance{};
				std::memcpy(&distance, code + 1, sizeof(distance));
				if (*code == 0xE8 && caller + 5 + distance == stub)
				{
					utils::hook::call(caller, print_error);
					++redirected;
				}
			}

			constexpr std::uint8_t chunk[] = {0x48, 0x89, 0x54, 0x24, 0x10, 0x5B, 0x5A, 0xC3};
			const auto intact = std::memcmp(reinterpret_cast<const void*>(stub + 3), chunk, sizeof(chunk)) == 0;
			load_timing::log_line(utils::string::va("[logger] lua error callers redirected %d/%d, chunk 0x27E213 %s",
				redirected, static_cast<int>(std::size(callers)), intact ? "intact" : "DAMAGED"));
		}
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (!game::environment::is_dedi())
			{
				// lua stuff
				utils::hook::jump(0x27CBB0_b, print_dev);   // debug
				redirect_lua_errors(); // error
				utils::hook::jump(0x1F6140_b, print);      // print

				if (game::environment::is_mp())
				{
					// CLEAN-STATE D10: 0x6BBB81 belongs to patches.cpp (warn_once_per_frame_stub, written last)
					utils::hook::jump(0x498BD0_b, print_warning); // dmWarn
					utils::hook::jump(0x498AD0_b, print); // dmLog
				}
			}

			utils::hook::copy_string(0x91ED90_b, "Could not look up \"%s\" entry of \"%s\" array in playerdata.ddl");

			com_error_hook.create(game::Com_Error, com_error_stub);

			logger_dev = dvars::register_bool("logger_dev", false, game::DVAR_FLAG_NONE | game::DVAR_FLAG_READ, "Print dev stuff");
		}
	};
}

REGISTER_COMPONENT(logger::component)
