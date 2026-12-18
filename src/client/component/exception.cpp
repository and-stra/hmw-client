#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "exception.hpp"
#include "scheduler.hpp"
#include "system_check.hpp"
#include "version.hpp"
#include "command.hpp"
#include "console.hpp"
#include "load_timing.hpp"
#include "test_mode.hpp"
#include "arxan.hpp"

#include <tlhelp32.h>
#include <csignal>

#include "game/dvars.hpp"
#include "game/game.hpp"

#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>
#include <utils/thread.hpp>
#include <utils/compression.hpp>
#include <utils/flags.hpp>

#include <exception/minidump.hpp>

#include <dbghelp.h>

#pragma comment(lib, "dbghelp.lib")

namespace exception
{
	namespace
	{
		thread_local struct
		{
			DWORD code = 0;
			PVOID address = nullptr;
		} exception_data;

		// EXC-1: the thread the game's main loop runs on, recorded when the filter is installed.
		// Only this thread may be recovered; every other thread's crash is fatal.
		DWORD main_thread_id = 0;

		// EXC-1: one dump per crash. A fault raised while the dump is written must not write a
		// second dump that hides the first.
		std::atomic_bool dump_in_progress{false};

		bool is_game_thread()
		{
			if (main_thread_id != 0)
			{
				return main_thread_id == GetCurrentThreadId();
			}

			return game::threadIds[game::THREAD_CONTEXT_MAIN] == GetCurrentThreadId();
		}

		void show_mouse_cursor()
		{
			while (ShowCursor(TRUE) < 0);
		}

		void display_error_dialog()
		{
			std::string error_str = utils::string::va("Fatal error (0x%08X) at 0x%p (0x%p).\n"
			                                          "A minidump has been written.\n\n",
			                                          exception_data.code, exception_data.address, 
			                                          reinterpret_cast<uint64_t>(exception_data.address) - game::base_address);

			if (!system_check::is_valid())
			{
				error_str += "Make sure to get supported game files to avoid such crashes!";
			}
			else
			{
				error_str += "Make sure to update your graphics card drivers and install operating system updates!";
			}

			utils::thread::suspend_other_threads();
			show_mouse_cursor();

			MSG_BOX_ERROR(error_str.data());
			TerminateProcess(GetCurrentProcess(), exception_data.code);
		}

		std::string get_timestamp()
		{
			tm ltime{};
			char timestamp[MAX_PATH] = {0};
			const auto time = _time64(nullptr);

			_localtime64_s(&ltime, &time);
			strftime(timestamp, sizeof(timestamp) - 1, "%Y-%m-%d-%H-%M-%S", &ltime);

			return timestamp;
		}

		std::vector<std::string> get_call_stack(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			std::vector<std::string> frames{};

			const auto process = GetCurrentProcess();
			SymSetOptions(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS | SYMOPT_LOAD_LINES);
			if (!SymInitialize(process, nullptr, TRUE))
			{
				return frames;
			}

			const auto cleanup = gsl::finally([&] { SymCleanup(process); });

			// StackWalk64 rewrites the context it walks: walk a copy, so the dump written after this
			// (and any handler after ours) still sees the real registers of the fault
			auto context_copy = *exceptioninfo->ContextRecord;
			auto* context = &context_copy;

			STACKFRAME64 frame{};
			frame.AddrPC.Offset = context->Rip;
			frame.AddrPC.Mode = AddrModeFlat;
			frame.AddrFrame.Offset = context->Rbp;
			frame.AddrFrame.Mode = AddrModeFlat;
			frame.AddrStack.Offset = context->Rsp;
			frame.AddrStack.Mode = AddrModeFlat;

			for (auto i = 0; i < 32; ++i)
			{
				if (!StackWalk64(IMAGE_FILE_MACHINE_AMD64, process, GetCurrentThread(), &frame, context, nullptr,
					SymFunctionTableAccess64, SymGetModuleBase64, nullptr))
				{
					break;
				}

				if (frame.AddrPC.Offset == 0)
				{
					break;
				}

				std::string text = utils::string::va("%-18s 0x%llX", "?", frame.AddrPC.Offset);

				std::array<char, sizeof(SYMBOL_INFO) + 256> buffer{};
				auto* symbol = reinterpret_cast<SYMBOL_INFO*>(buffer.data());
				symbol->SizeOfStruct = sizeof(SYMBOL_INFO);
				symbol->MaxNameLen = 255;

				DWORD64 displacement = 0;
				if (SymFromAddr(process, frame.AddrPC.Offset, &displacement, symbol))
				{
					text = utils::string::va("%s+0x%llX", symbol->Name, displacement);
					text += utils::string::va(" 0x%llX", frame.AddrPC.Offset);

					IMAGEHLP_LINE64 line{};
					line.SizeOfStruct = sizeof(line);
					DWORD line_displacement = 0;
					if (SymGetLineFromAddr64(process, frame.AddrPC.Offset, &line_displacement, &line))
					{
						text += utils::string::va(" (%s:%lu)", line.FileName, line.LineNumber);
					}
				}

				frames.push_back(text);
			}

			return frames;
		}

		bool is_committed(std::uint64_t address);

		// CF4 (18 Dec): the material texture lookup (0x6ADAD0-0x6ADB40 and its inlined copies) scans a
		// material's texture table for a hash with no end check, so a material that lacks a texture its
		// techset wants crashes there. The material pointer sits in a register: print the name of every
		// register that points to a named asset (first field = name), so the report names the culprit.
		std::string get_asset_name(const std::uint64_t address)
		{
			if (address < 0x10000 || (address & 7) || !is_committed(address) || !is_committed(address + 7))
			{
				return {};
			}

			const auto text = *reinterpret_cast<const std::uint64_t*>(address);
			if (text < 0x10000 || !is_committed(text))
			{
				return {};
			}

			std::string name;
			for (auto i = 0ull; i < 96; ++i)
			{
				if (((text + i) & 0xFFF) == 0 && !is_committed(text + i))
				{
					return {};
				}

				const auto c = *reinterpret_cast<const char*>(text + i);
				if (c == '\0')
				{
					return name.size() >= 4 ? name : std::string{};
				}

				if (c < 0x21 || c > 0x7E)
				{
					return {};
				}

				name.push_back(c);
			}

			return {};
		}

		std::string generate_crash_info(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			std::string info{};
			const auto line = [&info](const std::string& text)
			{
				info.append(text);
				info.append("\r\n");
			};

			line("HorizonMW Crash Dump");
			line("");
			line("Version: "s + VERSION);
			line("Environment: "s + game::environment::get_string());
			line("Timestamp: "s + get_timestamp());
			line("Clean game: "s + (system_check::is_valid() ? "Yes" : "No"));
			line(utils::string::va("Exception: 0x%08X", exceptioninfo->ExceptionRecord->ExceptionCode));
			line(utils::string::va("Address: 0x%llX", exceptioninfo->ExceptionRecord->ExceptionAddress));
			line(utils::string::va("Base: 0x%llX", game::base_address));
			line(utils::string::va("Process: %u", GetCurrentProcessId()));

#pragma warning(push)
#pragma warning(disable: 4996)
			OSVERSIONINFOEXA version_info;
			ZeroMemory(&version_info, sizeof(version_info));
			version_info.dwOSVersionInfoSize = sizeof(version_info);
			GetVersionExA(reinterpret_cast<LPOSVERSIONINFOA>(&version_info));
#pragma warning(pop)

			line(utils::string::va("OS Version: %u.%u", version_info.dwMajorVersion, version_info.dwMinorVersion));

			// MWX: a readable call stack, so last_crash (debug interface / MCP) shows where it died
			line("");
			line("Call stack:");
			for (const auto& frame : get_call_stack(exceptioninfo))
			{
				line("  " + frame);
			}

			const auto* context = exceptioninfo->ContextRecord;
			const std::pair<const char*, std::uint64_t> registers[] = {
				{"rax", context->Rax}, {"rbx", context->Rbx}, {"rcx", context->Rcx}, {"rdx", context->Rdx},
				{"rsi", context->Rsi}, {"rdi", context->Rdi}, {"rbp", context->Rbp}, {"rsp", context->Rsp},
				{"r8", context->R8}, {"r9", context->R9}, {"r10", context->R10}, {"r11", context->R11},
				{"r12", context->R12}, {"r13", context->R13}, {"r14", context->R14}, {"r15", context->R15},
			};

			line("");
			line("Registers:");
			for (const auto& [name, value] : registers)
			{
				const auto asset = get_asset_name(value);
				line(utils::string::va("  %s: 0x%llX%s%s", name, value, asset.empty() ? "" : "  -> ", asset.data()));
			}

			return info;
		}

		void write_minidump(const LPEXCEPTION_POINTERS exceptioninfo, const char* prefix = "hmw-mod-crash")
		{
			const std::string crash_name = utils::string::va("minidumps/%s-%d-%s.zip", prefix,
			                                                 game::environment::get_real_mode(),
			                                                 get_timestamp().data());

			const auto info = generate_crash_info(exceptioninfo);

			utils::compression::zip::archive zip_file{};
			zip_file.add("crash.dmp", create_minidump(exceptioninfo));
			zip_file.add("info.txt", info);
			zip_file.write(crash_name, "HorizonMW Crash Dump");

			// MWX: the same text next to the dump, readable without unpacking the zip
			// (last_crash in the debug interface / MCP)
			utils::io::create_directory("mwx-logs");
			utils::io::write_file("mwx-logs/last_crash.txt",
				crash_name + "\n\n" + info);
		}

		// STAB-0: the early-init crash is a DEP *execute* violation at an address outside every
		// module (0x3bf36ae2 twice, WER BEX64). It never reaches the unhandled-exception filter, so
		// there was no dump. A vectored handler sees it first: one dump plus a line with the
		// page state, then the normal dispatch continues. Only execute faults are handled -
		// Arxan raises other exceptions on purpose.
		std::atomic_bool execute_fault_dumped{false};

		// STAB-7 (2 Dec 2026): survive calls into memory that holds no code.
		//
		// QUEUE-14: 5 dumps, all identical - the main thread, inside Arxan's obfuscated code, "calls"
		// 0x3BF36AE2 (MEM_FREE) with the return address game+0x118030BA on the stack, at early init,
		// at quit and during the screenshot readback (RTSS loaded). The call is a push/jmp pair in
		// Arxan code whose target is computed; when the computation is off, the target is that
		// fixed, unmapped address. The continuation at 0x118030BA does not use the call's result
		// (it stores constants and continues its state machine). So the fault is answered like an
		// empty function: return to the caller (rax: see STAB-15 below, the result is used).
		//
		// The second shape: a new thread whose start address is unmapped (the RTSS-reservation fault,
		// N13's no-frame driver threads). That thread has run no code yet and owns nothing, so it
		// is ended with ExitThread(0) instead of taking the process down.
		//
		// Both only when the target page holds no committed memory. Every recovery is logged.
		bool fault_recovery_enabled = true; // -no-fault-recovery turns it off (A/B tests)
		std::atomic_int recoveries{0};
		constexpr int max_recoveries = 32;

		bool is_committed(const std::uint64_t address)
		{
			MEMORY_BASIC_INFORMATION mbi{};
			return VirtualQuery(reinterpret_cast<void*>(address), &mbi, sizeof(mbi)) != 0 && mbi.State == MEM_COMMIT;
		}

		bool is_in_game_image(const std::uint64_t address)
		{
			if (!game::base_address)
			{
				return false;
			}

			const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(game::base_address);
			const auto* nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(game::base_address + dos->e_lfanew);
			return address >= game::base_address && address < game::base_address + nt->OptionalHeader.SizeOfImage;
		}

		std::uint64_t get_thread_start_address()
		{
			using query_t = LONG(NTAPI*)(HANDLE, ULONG, PVOID, ULONG, PULONG);
			static const auto query = reinterpret_cast<query_t>(
				GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtQueryInformationThread"));

			std::uint64_t start{};
			constexpr ULONG thread_query_set_win32_start_address = 9;
			if (!query || query(GetCurrentThread(), thread_query_set_win32_start_address, &start, sizeof(start), nullptr) < 0)
			{
				return 0;
			}

			return start;
		}

		// STAB-15 (3 Dec 2026): the caller does use the result. QUEUE-15 addendum 2 dump
		// (hmw-mod-firstchance-1-2026-12-03-06-15-03): after a recovery with return 0, Arxan's
		// state machine reached game+0x11AD2C97 `mov rax,[rax]; movzx eax,byte [rax]` with rax = 0
		// and died (3 of 20 cold starts on 394f6f3d, no dump). So the recovered call returns a
		// "null object" instead: a page whose every qword points to a zero page, so one or two
		// dereferences at any offset read 0 and writes land in our own memory.
		alignas(4096) std::uint8_t null_object_zero_page[4096]{};
		alignas(4096) std::uint64_t null_object_page[512]{};

		std::uint64_t get_null_object()
		{
			static const auto object = []
			{
				for (auto& entry : null_object_page)
				{
					entry = reinterpret_cast<std::uint64_t>(null_object_zero_page);
				}

				return reinterpret_cast<std::uint64_t>(null_object_page);
			}();

			return object;
		}

		bool try_recover_bad_call(const LPEXCEPTION_POINTERS exceptioninfo, const std::uint64_t address)
		{
			auto* context = exceptioninfo->ContextRecord;
			if (context->Rip != address || is_committed(address) || !is_committed(context->Rsp))
			{
				return false;
			}

			const auto return_address = *reinterpret_cast<const std::uint64_t*>(context->Rsp);
			const char* action = nullptr;

			if (address == get_thread_start_address())
			{
				// the thread's first instruction: end the thread, nothing has run on it
				context->Rcx = 0;
				context->Rip = reinterpret_cast<std::uint64_t>(&ExitThread);
				action = "thread start address unmapped - thread ended";
			}
			else if (is_in_game_image(return_address) && is_committed(return_address))
			{
				// a call from game code: return to the caller as if the callee did nothing
				context->Rax = get_null_object();
				context->Rip = return_address;
				context->Rsp += 8;
				action = "call from game code - returned the null object to the caller";
			}
			else
			{
				return false;
			}

			if (++recoveries > max_recoveries)
			{
				return false; // something loops on it: let the crash path take over
			}

			load_timing::log_line(utils::string::va(
				"[crash] STAB-7 recovered execute fault at 0x%llX on thread %u (main thread %d), return 0x%llX "
				"(game+0x%llX): %s [%d]",
				static_cast<unsigned long long>(address), GetCurrentThreadId(), is_game_thread() ? 1 : 0,
				static_cast<unsigned long long>(return_address),
				static_cast<unsigned long long>(is_in_game_image(return_address) ? return_address - game::base_address : 0),
				action, recoveries.load()));
			return true;
		}

		// QUEUE-19 12f (N20): the Arxan guard probe reads UI_Init's dvar table (game+0x29BAE08)
		// before Com_Init fills it - the rdtsc draw alone decides, nothing to reorder. Before the
		// first main-thread frame the process restarts itself once with -n20-restarted (a
		// restarted process crashes normally, so a bad draw cannot loop).
		void n20_restart_self(const char* shape)
		{
			load_timing::log_line(utils::string::va(
				"[crash] N20 self-restart (%s): releasing the startup lock and starting a fresh process",
				shape));
			load_timing::release_startup_lock();

			std::string command_line = GetCommandLineA();
			command_line += " -n20-restarted";

			STARTUPINFOA startup_info{};
			startup_info.cb = sizeof(startup_info);
			PROCESS_INFORMATION process_info{};
			if (CreateProcessA(nullptr, command_line.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr,
				&startup_info, &process_info))
			{
				CloseHandle(process_info.hThread);
				CloseHandle(process_info.hProcess);
			}

			TerminateProcess(GetCurrentProcess(), 0xA20);
			Sleep(1000);
			std::abort();
		}

		bool n20_try_restart(const char* shape)
		{
			if (utils::flags::has_flag("n20-restarted") || load_timing::first_frame_done())
			{
				return false;
			}

			n20_restart_self(shape);
			return true;
		}

		// STAB-16 (3 Dec 2026): Arxan's SHA-1 check routine (constants 0x67452301/0x5A827999/... in
		// its frame) sometimes runs with a null buffer pointer: game+0x119F4000 loads [rbp+0x30] = 0,
		// game+0x11AD2C97 `mov rax,[rax]` faults. Identical registers in every dump (e407f9af and
		// 786c94d6), about 1 in 15 cold starts, no STAB-7 involved. The same frame holds the
		// 0x3BF36AE2 / game+0x118030BA values of the STAB-7 bad call: one routine, two failure shapes.
		// Recover like STAB-7: point the variable and rax at the null object, so it hashes zeros.
		std::atomic_int null_hash_recoveries{0};

		bool try_recover_null_hash_pointer(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			const auto* record = exceptioninfo->ExceptionRecord;
			auto* context = exceptioninfo->ContextRecord;

			if (record->ExceptionCode != EXCEPTION_ACCESS_VIOLATION || record->NumberParameters < 2 ||
				record->ExceptionInformation[0] != 0 || record->ExceptionInformation[1] != 0 ||
				!game::base_address || context->Rip != game::base_address + 0x11AD2C97 || context->Rax != 0 ||
				!is_committed(context->Rbp + 0x30) || *reinterpret_cast<std::uint64_t*>(context->Rbp + 0x30) != 0)
			{
				return false;
			}

			if (++null_hash_recoveries > max_recoveries)
			{
				return false;
			}

			// QUEUE-19 12f: before the first frame this is the N20 startup race, not a recoverable
			// hash glitch - restart instead of fabricating a null hash.
			if (n20_try_restart("STAB-16 null hash pointer"))
			{
				return false;
			}

			// QUEUE-19 12d arm D: -stab16-fulldump writes one diagnostic dump for the first
			// STAB-16 first-chance (game image + registers, no full memory), then lets the crash
			// happen. Two dumps per process at most.
			if (utils::flags::has_flag("stab16-fulldump"))
			{
				static std::atomic_int stab16_dumps{0};
				const auto index = stab16_dumps.fetch_add(1);
				if (index < 2)
				{
					const std::string path = utils::string::va("minidumps/n20-d-%d.dmp", index + 1);
					CreateDirectoryA("minidumps", nullptr);
					const std::uintptr_t image_begin = static_cast<std::uintptr_t>(game::base_address);
					std::uintptr_t image_end = image_begin;
					if (image_begin != 0)
					{
						const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(image_begin);
						const auto* nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(image_begin + dos->e_lfanew);
						image_end = image_begin + nt->OptionalHeader.SizeOfImage;
					}
					const auto written =
					    exception::create_stab16_dump(path.data(), exceptioninfo, image_begin, image_end);
					load_timing::log_line(utils::string::va(
						"[crash] STAB-16 arm D dump %s: %s", path.data(), written ? "written" : "failed"));
				}
				return false;
			}

			*reinterpret_cast<std::uint64_t*>(context->Rbp + 0x30) = get_null_object();
			context->Rax = get_null_object();

			load_timing::log_line(utils::string::va(
				"[crash] STAB-16 recovered null hash pointer at game+0x11AD2C97 on thread %u (main thread %d) [%d]",
				GetCurrentThreadId(), is_game_thread() ? 1 : 0, null_hash_recoveries.load()));
			return true;
		}

		// STAB-17 (3 Dec 2026): the same broken frame also holds a garbage output pointer
		// ([rbp+0x38] = 0x6000000000). After a STAB-16 recovery the routine stores its result with
		// `mov [rax+4],edx` at game+0x119F6BEE (MERGE-6 dump 09:49:26) and then leaves to game code
		// (`lea rsp,[rbp+0x20]; ...; jmp game+0x56CD91`). Skip that one store when its target is not
		// committed memory, so the routine exits normally.
		bool try_skip_bad_hash_store(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			const auto* record = exceptioninfo->ExceptionRecord;
			auto* context = exceptioninfo->ContextRecord;

			if (record->ExceptionCode != EXCEPTION_ACCESS_VIOLATION || record->NumberParameters < 2 ||
				record->ExceptionInformation[0] != 1 || !game::base_address ||
				context->Rip != game::base_address + 0x119F6BEE ||
				is_committed(record->ExceptionInformation[1]))
			{
				return false;
			}

			if (++null_hash_recoveries > max_recoveries)
			{
				return false;
			}

			context->Rip += 3; // mov dword ptr [rax+4], edx

			load_timing::log_line(utils::string::va(
				"[crash] STAB-17 skipped bad hash store to 0x%llX at game+0x119F6BEE on thread %u (main thread %d) [%d]",
				static_cast<unsigned long long>(record->ExceptionInformation[1]), GetCurrentThreadId(),
				is_game_thread() ? 1 : 0, null_hash_recoveries.load()));
			return true;
		}

		LONG WINAPI execute_fault_handler(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			const auto* record = exceptioninfo->ExceptionRecord;

			if (fault_recovery_enabled &&
				(try_recover_null_hash_pointer(exceptioninfo) || try_skip_bad_hash_store(exceptioninfo)))
			{
				return EXCEPTION_CONTINUE_EXECUTION;
			}

			// STAB-12 (3 Dec 2026): WER saw c0000096 at game+0x31FF13 twice (PLAY ONLINE, quit) with
			// no dump and no [crash] line - the unhandled filter never ran. 0x31FF13 is in Arxan's
			// encrypted bytes (nothing references it): a jump into data, like 0x3BF36AE2. Log every
			// first-chance privileged/illegal instruction (max 20) and dump the first one (named
			// hmw-mod-firstchance-*: not a crash by itself, the process may go on). If these
			// show up in runs that go on normally, Arxan raises them on purpose: report that.
			// STAB-14: also read/write faults inside Arxan's own code section (the second .text,
			// RVA 0x11436000-0x11B14600): QUEUE-15 saw 3 cold starts die at game+0x11AD2C97
			// (`mov rax,[rax]` in an Arxan check loop) with no dump and no [crash] line either.
			const auto fault_address = reinterpret_cast<std::uint64_t>(record->ExceptionAddress);
			const auto arxan_access_fault = record->ExceptionCode == EXCEPTION_ACCESS_VIOLATION &&
				record->NumberParameters >= 2 && record->ExceptionInformation[0] != 8 &&
				game::base_address && fault_address >= game::base_address + 0x11436000 &&
				fault_address < game::base_address + 0x11B14600;

			// QUEUE-19 N21: first-chance logging/dumps are a test tool (-mwx-test); the crash
			// recovery above stays on for normal runs.
			static const bool first_chance_tools = test_mode::is_test_run();

			if (first_chance_tools && (record->ExceptionCode == STATUS_PRIVILEGED_INSTRUCTION ||
				record->ExceptionCode == STATUS_ILLEGAL_INSTRUCTION || arxan_access_fault))
			{
				static std::atomic_int logged{0};
				static std::atomic_bool dumped{false};
				const auto address = reinterpret_cast<std::uint64_t>(record->ExceptionAddress);

				if (++logged <= 20)
				{
					load_timing::log_line(utils::string::va(
						"[crash] STAB-12 first-chance 0x%08X at 0x%llX (game+0x%llX) on thread %u (main thread %d)%s%s",
						record->ExceptionCode, static_cast<unsigned long long>(address),
						static_cast<unsigned long long>(is_in_game_image(address) ? address - game::base_address : 0),
						GetCurrentThreadId(), is_game_thread() ? 1 : 0,
						arxan_access_fault ? utils::string::va(" %s 0x%llX",
							record->ExceptionInformation[0] ? "write" : "read",
							static_cast<unsigned long long>(record->ExceptionInformation[1])) : "",
						dumped.load() ? "" : " - writing one dump"));
				}

				if (!dumped.exchange(true) && !dump_in_progress.exchange(true))
				{
					arxan::flush_integrity_sites(); // C1: the check sites seen before the trap
					write_minidump(exceptioninfo, "hmw-mod-firstchance");
					dump_in_progress = false;
				}

				return EXCEPTION_CONTINUE_SEARCH;
			}

			if (record->ExceptionCode != EXCEPTION_ACCESS_VIOLATION || record->NumberParameters < 2 ||
				record->ExceptionInformation[0] != 8)
			{
				return EXCEPTION_CONTINUE_SEARCH;
			}

			if (fault_recovery_enabled &&
				try_recover_bad_call(exceptioninfo, record->ExceptionInformation[1]))
			{
				return EXCEPTION_CONTINUE_EXECUTION;
			}

			if (execute_fault_dumped.exchange(true) || dump_in_progress.exchange(true))
			{
				return EXCEPTION_CONTINUE_SEARCH;
			}

			const auto address = record->ExceptionInformation[1];
			MEMORY_BASIC_INFORMATION mbi{};
			VirtualQuery(reinterpret_cast<void*>(address), &mbi, sizeof(mbi));

			char owner[MAX_PATH]{};
			HMODULE owner_module{};
			if (mbi.AllocationBase && GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
				GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, static_cast<LPCSTR>(mbi.AllocationBase), &owner_module))
			{
				GetModuleFileNameA(owner_module, owner, sizeof(owner));
			}

			load_timing::log_line(utils::string::va(
				"[crash] STAB-0 execute fault at 0x%llX on thread %u: state 0x%X protect 0x%X "
				"allocbase 0x%llX allocprotect 0x%X type 0x%X owner '%s' - writing one dump",
				static_cast<unsigned long long>(address), GetCurrentThreadId(), mbi.State, mbi.Protect,
				reinterpret_cast<unsigned long long>(mbi.AllocationBase), mbi.AllocationProtect, mbi.Type, owner));

			// QUEUE-19 12f: the N20 startup race also ends as an execute fault at 0x0 before the menu.
			if (address == 0 && n20_try_restart("execute fault at 0x0"))
			{
				return EXCEPTION_CONTINUE_SEARCH;
			}

			write_minidump(exceptioninfo);
			dump_in_progress = false;
			return EXCEPTION_CONTINUE_SEARCH;
		}

		// STAB abort (2 Dec 2026): WER shows c0000409 code 7 at mwx.exe abort+0x35 (0x2c367d in
		// 0.0.0.389) - std::terminate/abort, which never reaches the exception filter, so there
		// was no dump and no reason. abort() raises SIGABRT first (process-wide), so this handler
		// sees every abort: one log line with the active C++ exception, one dump, exit code 3.
		std::string describe_current_exception()
		{
			const auto current = std::current_exception();
			if (!current)
			{
				return "no active exception (abort/terminate called directly, e.g. a joinable std::thread destroyed)";
			}

			try
			{
				std::rethrow_exception(current);
			}
			catch (const std::exception& e)
			{
				return std::string("std::exception: ") + e.what();
			}
			catch (...)
			{
				return "non-std exception";
			}
		}

		std::atomic_bool abort_dumped{false};

		void dump_abort(const char* source)
		{
			if (abort_dumped.exchange(true) || dump_in_progress.exchange(true))
			{
				TerminateProcess(GetCurrentProcess(), 3);
			}

			load_timing::log_line(utils::string::va("[crash] %s on thread %u (main thread %d): %s - one dump, exiting",
				source, GetCurrentThreadId(), is_game_thread() ? 1 : 0, describe_current_exception().data()));

			CONTEXT context{};
			RtlCaptureContext(&context);
			EXCEPTION_RECORD record{};
			record.ExceptionCode = STATUS_STACK_BUFFER_OVERRUN; // what WER reports for abort (code 7)
			record.ExceptionAddress = reinterpret_cast<void*>(context.Rip);
			EXCEPTION_POINTERS pointers{&record, &context};
			write_minidump(&pointers);

			TerminateProcess(GetCurrentProcess(), 3);
		}

		void abort_signal_handler(int)
		{
			dump_abort("abort (SIGABRT)");
		}

		void terminate_handler()
		{
			dump_abort("std::terminate");
		}

		bool is_harmless_error(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			const auto code = exceptioninfo->ExceptionRecord->ExceptionCode;
			return code == STATUS_INTEGER_OVERFLOW || code == STATUS_FLOAT_OVERFLOW || code == STATUS_SINGLE_STEP;
		}

		LONG WINAPI exception_filter(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			if (is_harmless_error(exceptioninfo))
			{
				return EXCEPTION_CONTINUE_EXECUTION;
			}

			const auto code = exceptioninfo->ExceptionRecord->ExceptionCode;

			// EXC-1: a fault inside the dump or the recovery must not write a second dump
			// (that is how 91% of the old dumps became 0xC0000025/0xC0000028 artefacts).
			if (dump_in_progress.exchange(true))
			{
				TerminateProcess(GetCurrentProcess(), code);
			}

			// the dump of the *original* exception, before anything else is done
			write_minidump(exceptioninfo);
			dump_in_progress = false;

			exception_data.code = code;
			exception_data.address = exceptioninfo->ExceptionRecord->ExceptionAddress;

			// EXC-1: no recovery in place. Com_Error cannot be entered from a crashed frame in
			// this build (ERR_DROP/ERR_DISCONNECT end or block the process), so every crash -
			// main thread or not - leaves exactly one dump of the original exception and exits
			// cleanly with the exception code. No second dump, no hidden dialog.
			load_timing::log_line(utils::string::va(
				"[crash] 0x%08X on thread %u (main thread %d): one dump, exiting",
				code, GetCurrentThreadId(), is_game_thread() ? 1 : 0));

			if (dvars::cg_legacyCrashHandling && dvars::cg_legacyCrashHandling->current.enabled)
			{
				display_error_dialog();
			}

			TerminateProcess(GetCurrentProcess(), code);
			return EXCEPTION_CONTINUE_SEARCH;
		}

		LPTOP_LEVEL_EXCEPTION_FILTER WINAPI set_unhandled_exception_filter_stub(LPTOP_LEVEL_EXCEPTION_FILTER)
		{
			// Don't register anything here...
			return &exception_filter;
		}
	}

	std::vector<std::string> get_thread_stacks(const unsigned int process_id)
	{
		std::vector<std::string> result;

		const auto process = GetCurrentProcess();
		SymSetOptions(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS);
		if (!SymInitialize(process, nullptr, TRUE))
		{
			return result;
		}

		const auto cleanup = gsl::finally([&] { SymCleanup(process); });

		const auto snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
		if (snapshot == INVALID_HANDLE_VALUE)
		{
			return result;
		}

		const auto close_snapshot = gsl::finally([&] { CloseHandle(snapshot); });

		THREADENTRY32 entry{};
		entry.dwSize = sizeof(entry);

		for (auto ok = Thread32First(snapshot, &entry); ok; ok = Thread32Next(snapshot, &entry))
		{
			if (entry.th32OwnerProcessID != process_id || entry.th32ThreadID == GetCurrentThreadId())
			{
				continue;
			}

			const auto thread = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION,
				FALSE, entry.th32ThreadID);
			if (thread == nullptr)
			{
				continue;
			}

			const auto close_thread = gsl::finally([&] { CloseHandle(thread); });

			SuspendThread(thread);

			CONTEXT context{};
			context.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;

			if (GetThreadContext(thread, &context))
			{
				STACKFRAME64 frame{};
				frame.AddrPC.Offset = context.Rip;
				frame.AddrPC.Mode = AddrModeFlat;
				frame.AddrFrame.Offset = context.Rbp;
				frame.AddrFrame.Mode = AddrModeFlat;
				frame.AddrStack.Offset = context.Rsp;
				frame.AddrStack.Mode = AddrModeFlat;

				result.push_back(utils::string::va("--- thread %u (rip 0x%llX) ---",
					entry.th32ThreadID, context.Rip));

				for (auto i = 0; i < 24; ++i)
				{
					if (!StackWalk64(IMAGE_FILE_MACHINE_AMD64, process, thread, &frame, &context, nullptr,
						SymFunctionTableAccess64, SymGetModuleBase64, nullptr))
					{
						break;
					}

					if (frame.AddrPC.Offset == 0)
					{
						break;
					}

					std::string text = utils::string::va("0x%llX", frame.AddrPC.Offset);

					IMAGEHLP_MODULE64 module{};
					module.SizeOfStruct = sizeof(module);
					if (SymGetModuleInfo64(process, frame.AddrPC.Offset, &module))
					{
						text += utils::string::va(" %s+0x%llX", module.ModuleName,
							frame.AddrPC.Offset - module.BaseOfImage);
					}

					result.push_back("    " + text);
				}
			}

			ResumeThread(thread);
		}

		return result;
	}

	// QUEUE-19 arm W: hardware write watchpoint on the pointer table the Arxan guard probe reads
	// (arm D: game+0x29BAE08, all zero at the crash, a pointer table once init has run). DR0, LEN 8,
	// RW = write, on this thread and every existing one; the first hit logs the writer's RIP, thread
	// id, the value and the load time, then disarms that thread only.
	constexpr std::uintptr_t n20_watch_offset = 0x29BAE08;
	constexpr std::uint64_t n20_dr7_arm = 0x1ULL | (0x1ULL << 16) | (0x3ULL << 18);
	std::atomic_bool n20_armed{false};

	bool n20_set_context(const HANDLE thread)
	{
		CONTEXT context{};
		context.ContextFlags = CONTEXT_DEBUG_REGISTERS;
		if (!GetThreadContext(thread, &context))
		{
			return false;
		}

		context.Dr0 = game::base_address + n20_watch_offset;
		context.Dr7 |= n20_dr7_arm;
		return SetThreadContext(thread, &context) != 0;
	}

	void n20_arm_all_threads()
	{
		if (!game::base_address)
		{
			return;
		}

		n20_set_context(GetCurrentThread());

		const auto process_id = GetCurrentProcessId();
		const auto thread_id = GetCurrentThreadId();
		const auto snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
		if (snapshot != INVALID_HANDLE_VALUE)
		{
			const auto close_snapshot = gsl::finally([&] { CloseHandle(snapshot); });

			THREADENTRY32 entry{};
			entry.dwSize = sizeof(entry);

			for (auto ok = Thread32First(snapshot, &entry); ok; ok = Thread32Next(snapshot, &entry))
			{
				if (entry.th32OwnerProcessID != process_id || entry.th32ThreadID == thread_id)
				{
					continue;
				}

				const auto thread = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_SET_CONTEXT,
					FALSE, entry.th32ThreadID);
				if (thread == nullptr)
				{
					continue;
				}

				const auto close_thread = gsl::finally([&] { CloseHandle(thread); });
				if (SuspendThread(thread) == static_cast<DWORD>(-1))
				{
					continue;
				}

				n20_set_context(thread);
				ResumeThread(thread);
			}
		}

		n20_armed = true;
		load_timing::log_line(utils::string::va("[n20-watch] armed on game+0x%llX (all threads)",
			static_cast<unsigned long long>(n20_watch_offset)));
	}

	LONG CALLBACK n20_single_step_handler(PEXCEPTION_POINTERS info)
	{
		const auto* record = info->ExceptionRecord;
		auto* context = info->ContextRecord;

		if (!n20_armed || record->ExceptionCode != EXCEPTION_SINGLE_STEP || (context->Dr6 & 0x1) == 0)
		{
			return EXCEPTION_CONTINUE_SEARCH;
		}

		const auto address = game::base_address + n20_watch_offset;
		const auto value = *reinterpret_cast<volatile std::uint64_t*>(address);
		// a data breakpoint reports the instruction *after* the store
		const auto rip = context->Rip >= game::base_address ? context->Rip - game::base_address : context->Rip;

		load_timing::log_line(utils::string::va(
			"[n20-watch] write at %.0f ms, thread %lu, after-store rip game+0x%llX, value 0x%llX",
			load_timing::elapsed_ms(), GetCurrentThreadId(), static_cast<unsigned long long>(rip),
			static_cast<unsigned long long>(value)));

		context->Dr7 &= ~0x1ULL;
		context->Dr6 = 0;
		return EXCEPTION_CONTINUE_EXECUTION;
	}

	class component final : public component_interface
	{
	public:
		component()
		{
			main_thread_id = GetCurrentThreadId();
			SetUnhandledExceptionFilter(exception_filter);
			fault_recovery_enabled = !utils::flags::has_flag("no-fault-recovery");
			get_null_object(); // built here, not inside the exception handler
			AddVectoredExceptionHandler(1, execute_fault_handler);
			AddVectoredExceptionHandler(1, n20_single_step_handler);
			signal(SIGABRT, abort_signal_handler);
			std::set_terminate(terminate_handler);
		}

		void post_load() override
		{
			main_thread_id = GetCurrentThreadId();
			SetUnhandledExceptionFilter(exception_filter);
			utils::hook::jump(SetUnhandledExceptionFilter, set_unhandled_exception_filter_stub, true);
		}

		void post_unpack() override
		{
			// QUEUE-19 arm W (REPLY-Q19-12e): game+0x29BAE08 is the pointer table the Arxan guard
			// probe reads before the game's init fills it (arm D dump). Watch its first write and
			// log the writer so the init can be run earlier (or the probe held back).
			if (utils::flags::has_flag("n20-watch"))
			{
				n20_arm_all_threads();
			}

			dvars::cg_legacyCrashHandling = dvars::register_bool("cg_legacyCrashHandling", 
				false, game::DVAR_FLAG_SAVED, "Toggle better crash handling");

			// EXC-1: `mwx_debug_crash main|worker` (test mode only) proves the filter: one dump
			// with the original AV, no 0xC0000025; the main-thread case recovers to the menu.
			if (!test_mode::is_test_run())
			{
				return;
			}

			command::add("mwx_debug_crash", [](const command::params& params)
			{
				const auto mode = params.size() > 1 ? std::string(params[1]) : std::string("main");
				if (mode == "worker")
				{
					console::info("[debug] forcing an access violation on a worker thread\n");
					std::thread([]()
					{
						std::this_thread::sleep_for(std::chrono::milliseconds(250));
						*reinterpret_cast<volatile int*>(1) = 1;
					}).detach();
					return;
				}

				console::info("[debug] forcing an access violation on the main thread\n");
				*reinterpret_cast<volatile int*>(1) = 1;
			});
		}
	};
}

REGISTER_COMPONENT(exception::component)
