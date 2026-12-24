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
// v24 (REPLY-CRASH-9): the first version detoured the engine's own box function at 0x5BCC20 - inside
// the game image, where Arxan's integrity check found it and killed the process right after post_load
// (game+0x11776FA6, integration 8d / 9 / 10). Nothing of the game is touched any more: the box the
// engine shows for Sys_Error / Sys_OutOfMemory is a WINDOWS message box, so MessageBoxW / MessageBoxA
// of user32.dll are detoured instead. Same logging, same fast exit in a test run.
//
// Every box is:
//   * written to the console (error), to mwx-logs\fatal.log (title, text, flags, open zone) and to the
//     tail of mwx-logs\load_times.log, which is what a hang dump carries;
//   * in a test run (-mwx-test) the process is ended with a distinctive exit code instead of showing
//     the box, so a runner fails fast with the reason in its log.
namespace fatal_box
{
	namespace
	{
		constexpr auto exit_code = 0xF471;

		utils::hook::detour box_a_hook;
		utils::hook::detour box_w_hook;

		std::string g_last;
		bool g_box_a_on = false;
		bool g_box_w_on = false;

		void log_box(const char* text, const char* title, const unsigned int flags)
		{
			const auto zone = fastfiles::get_current_fastfile();

			const std::string line = utils::string::va("[fatal] \"%s\" \"%s\" flags=%#x zone=%s",
				title ? title : "", text ? text : "", flags, zone.c_str());

			g_last = line;
			console::error("%s\n", line.c_str());
			utils::io::write_file("mwx-logs/fatal.log", line + "\n", true);
			// the hang dump carries the load_times tail: the reason is in it from now on
			utils::io::write_file("mwx-logs/load_times.log", line + "\n", true);
		}

		bool exit_instead_of_box()
		{
			if (!test_mode::is_test_run())
			{
				return false;
			}

			// no box in a test run: fail fast, the log has the reason
			console::error("[fatal] test run: exiting with %#x instead of showing the box\n", exit_code);
			TerminateProcess(GetCurrentProcess(), exit_code);
			return true;
		}

		int WINAPI box_a_stub(HWND owner, LPCSTR text, LPCSTR title, UINT type)
		{
			log_box(text, title, type);
			if (exit_instead_of_box())
			{
				return 0;
			}

			return box_a_hook.invoke<int>(owner, text, title, type);
		}

		int WINAPI box_w_stub(HWND owner, LPCWSTR text, LPCWSTR title, UINT type)
		{
			// the wide text as UTF-8 for the log (the engine's own boxes are ANSI, but a library's
			// box may be wide and must be logged all the same)
			const auto to_utf8 = [](LPCWSTR value) -> std::string
			{
				if (!value)
				{
					return {};
				}

				const auto size = WideCharToMultiByte(CP_UTF8, 0, value, -1, nullptr, 0, nullptr, nullptr);
				if (size <= 1)
				{
					return {};
				}

				std::string out(static_cast<size_t>(size - 1), '\0');
				WideCharToMultiByte(CP_UTF8, 0, value, -1, out.data(), size, nullptr, nullptr);
				return out;
			};

			const auto text_utf8 = to_utf8(text);
			const auto title_utf8 = to_utf8(title);
			log_box(text_utf8.c_str(), title_utf8.c_str(), type);
			if (exit_instead_of_box())
			{
				return 0;
			}

			return box_w_hook.invoke<int>(owner, text, title, type);
		}

		void* exported(const char* name)
		{
			// no console here: post_load runs before the console component's printf detour exists,
			// and console::print then invokes an empty detour (execute fault at 0x0, 24 Dec).
			return reinterpret_cast<void*>(GetProcAddress(GetModuleHandleA("user32.dll"), name));
		}
	}

	class component final : public component_interface
	{
	public:
		void post_load() override
		{
			// NOTHING of the game image: the box is a Windows API call (user32.dll), so the detours
			// live in a system DLL - Arxan's integrity check does not look there.
			// No console output here (see exported()): the line below is printed in post_unpack.
			const auto box_a = exported("MessageBoxA");
			if (box_a)
			{
				box_a_hook.create(box_a, box_a_stub);
			}

			const auto box_w = exported("MessageBoxW");
			if (box_w)
			{
				box_w_hook.create(box_w, box_w_stub);
			}

			g_box_a_on = box_a != nullptr;
			g_box_w_on = box_w != nullptr;
		}

		void post_unpack() override
		{
			console::info("[fatal] message box hooks: MessageBoxA %s, MessageBoxW %s\n",
				g_box_a_on ? "on" : "off", g_box_w_on ? "on" : "off");

			command::add("mwx_fatal", []()
			{
				console::print(console::con_type_info, "[fatal] last: %s\n",
					g_last.empty() ? "(none)" : g_last.c_str());
			});
		}
	};
}

REGISTER_COMPONENT(fatal_box::component)
