#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "command.hpp"
#include "console.hpp"
#include "fastfiles.hpp"
#include "test_mode.hpp"

#include "game/game.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <utils/nt.hpp>

// v19 point 1 (integrator): a fatal box must never look like a hang again.
//
// The engine shows a message box for Sys_Error and Sys_OutOfMemory (0x5BCC20: text, title, flags; the
// callers are 0x1D8DC0 and the error paths around it). A box blocks the process with no console output,
// so a crash looked like a freeze - and the "10 zones" stall (ZL-5) was reported as a hang.
//
// Now every box is:
//   * written to the console (error), to mwx-logs\fatal.log (title, text, open zone, caller) and to the
//     tail of mwx-logs\load_times.log, which is what a hang dump carries;
//   * in a test run (-mwx-test) the process is ended with a distinctive exit code instead of showing
//     the box, so a runner fails fast with the reason in its log.
namespace fatal_box
{
	namespace
	{
		constexpr auto exit_code = 0xF471;

		utils::hook::detour box_hook;

		std::string g_last;

		// the engine function takes FOUR register arguments (rcx, rdx, r8, r9d - read in the menu dump:
		// the prologue stores all four and the fourth is an int). The v19 order (text, title, flags) is
		// the first three; the fourth is passed through untouched, so the original call is exactly what
		// the engine made.
		void log_box(const char* text, const char* title, const unsigned int flags, const unsigned int code)
		{
			const auto zone = fastfiles::get_current_fastfile();
			const auto caller = reinterpret_cast<std::uintptr_t>(_ReturnAddress());

			const std::string line = utils::string::va(
				"[fatal] \"%s\" \"%s\" flags=%#x code=%#x zone=%s caller=%#zx", title ? title : "",
				text ? text : "", flags, code, zone.c_str(), caller);

			g_last = line;
			console::error("%s\n", line.c_str());
			utils::io::write_file("mwx-logs/fatal.log", line + "\n", true);
			// the hang dump carries the load_times tail: the reason is in it from now on
			utils::io::write_file("mwx-logs/load_times.log", line + "\n", true);
		}

		int box_stub(const char* text, const char* title, const unsigned int flags, const unsigned int code)
		{
			log_box(text, title, flags, code);

			if (test_mode::is_test_run())
			{
				// no box in a test run: fail fast, the log has the reason
				console::error("[fatal] test run: exiting with %#x instead of showing the box\n", exit_code);
				TerminateProcess(GetCurrentProcess(), exit_code);
				return 0;
			}

			return box_hook.invoke<int>(text, title, flags, code);
		}
	}

	class component final : public component_interface
	{
	public:
		void post_load() override
		{
			// base_address is set by main() before post_load; `auto box_address = 0x5BCC20_b;` at
			// namespace scope was evaluated before that, so the hook was created at 0x5BCC20 and the
			// loader showed "Unable to create hook at location: 00000000005BCC20" in every match
			// (MODES, lane 2, 24 Dec 20:16)
			// lane 2 experiment (24 Dec 20:26): off to test whether the v19 hook itself breaks the start\n			// box_hook.create(0x5BCC20_b, box_stub);
		}

		void post_unpack() override
		{
			command::add("mwx_fatal", []()
			{
				console::print(console::con_type_info, "[fatal] last: %s\n",
					g_last.empty() ? "(none)" : g_last.c_str());
			});
		}
	};
}

REGISTER_COMPONENT(fatal_box::component)
