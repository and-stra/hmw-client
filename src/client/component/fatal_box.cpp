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

		bool box_a_ok = false;
		bool box_w_ok = false;

		std::string g_last;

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

			// v25: WHERE the box came from. The stack says which check raised it - the attachment
			// pool's limit (256) is one of them and its constant is not findable statically (Arxan),
			// so the next crash names the caller instead.
			void* frames[16]{};
			const auto count = RtlCaptureStackBackTrace(2, 16, frames, nullptr);
			std::string trace = "[fatal] stack:";
			for (unsigned short i = 0; i < count; i++)
			{
				const auto address = reinterpret_cast<std::uintptr_t>(frames[i]);
				const auto offset = address >= game::base_address ? address - game::base_address : address;
				trace += utils::string::va(" %#zx", offset);
			}

			utils::io::write_file("mwx-logs/fatal.log", trace + "\n", true);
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

		// no console:: here: this runs in post_load, where the console component has not created its
		// printf detour yet (that call was the start crash of 10b / 10c). The result is logged in
		// post_unpack.
		void* exported(const char* name)
		{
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
			//
			// NO console:: call here (v25): the console component creates its printf detour in its
			// own post_unpack, and a line from here went through an empty detour -> jump to 0, the
			// start crash of 10b / 10c. The state is reported in post_unpack.
			// the same shape as MAIN's 88d959ae: resolve once, keep the flags, log in post_unpack
			const auto box_a = exported("MessageBoxA");
			box_a_ok = box_a != nullptr;
			if (box_a_ok)
			{
				box_a_hook.create(box_a, box_a_stub);
			}

			const auto box_w = exported("MessageBoxW");
			box_w_ok = box_w != nullptr;
			if (box_w_ok)
			{
				box_w_hook.create(box_w, box_w_stub);
			}
		}

		void post_unpack() override
		{
			console::info("[fatal] message box hooks: MessageBoxA %s, MessageBoxW %s\n",
				box_a_ok ? "on" : "off", box_w_ok ? "on" : "off");

			command::add("mwx_fatal", []()
			{
				console::print(console::con_type_info, "[fatal] last: %s\n",
					g_last.empty() ? "(none)" : g_last.c_str());
			});
		}
	};
}

REGISTER_COMPONENT(fatal_box::component)
