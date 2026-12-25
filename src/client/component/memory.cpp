#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "memory.hpp"

#include "fastfiles.hpp"
#include "load_timing.hpp"
#include "command.hpp"
#include "console.hpp"
#include "scheduler.hpp"

#include "game/game.hpp"

#include <mutex>
#include <unordered_map>
#include <utils/hook.hpp>
#include <utils/flags.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

namespace memory
{
	namespace
	{
		constexpr auto mem_low_size = 0x80000000ui64 * 2; // default: 0x80000000
		constexpr auto mem_high_size = 0x80000000ui64 * 2; // default: 0x80000000

		// ERA-SPLIT (24 Dec 2026): the stock 1 MB carries the scripts of all zones; stock + HMW use
		// nearly all of it and the era copies (mwx_ui C, 632 KB of scriptfiles) do not fit - the
		// engine shows the invisible "out of memory (7)" box at the zone load (REPLY-SCRIPTMEM).
		//
		// v25 (REPLY-CRASH-10, decision): the ORIGINAL sizes. Resizing the script memory moves our own
		// chunk and breaks the script addresses - a GSC far call carries a 3 byte code offset (max
		// 0xFFFFFF = 16.78 MB from the start of the script memory) and our chunk is taken from the TOP
		// of the high pool:
		//   low 1 MB + high (1 + 16) MB -> our chunk starts at 2 MB  (original: ok)
		//   low 8 MB + high (8 + 16) MB -> our chunk starts at 16 MB (the "8x": every far call into our
		//                                 scripts jumped wild once a level ran, 0x3C5B378)
		// So: 1 MB / 1 MB + custom, exactly as the engine ships it. ZONES' C3 does not need the resize.
		// The usage is still logged at every level start (memory::log_script_memory) - if the stock 1 MB
		// runs out again, the line shows it before the invisible "out of memory (7)" box does.
		constexpr auto script_mem_low_size = 0x100000ui64; // default (unchanged)
		constexpr auto script_mem_high_size = 0x100000ui64 + custom_script_mem_size; // default + our chunk

		// the highest offset a GSC far call can address (3 bytes)
		constexpr auto script_mem_far_call_limit = 0x1000000ui64;

		// where our own chunk starts (low + stock high): it must stay well below the far-call limit
		constexpr auto script_mem_custom_start = script_mem_low_size + 0x100000ui64;
		static_assert(script_mem_custom_start < script_mem_far_call_limit,
			"our script chunk must start below the 3 byte far-call limit (16 MB): low 1 MB + stock "
			"high 1 MB = 2 MB, see REPLY-CRASH-10");

		constexpr auto phys_mem_low_size = 0x700000000ui64; // default: 0x700000000
		constexpr auto phys_mem_high_size = 0x300000000i64; // default: 0x300000000

		constexpr auto pmem_alloc_size =
			mem_low_size +
			mem_high_size +
			script_mem_low_size +
			script_mem_high_size +
			phys_mem_low_size +
			phys_mem_high_size;

		constexpr auto mem_low_buf = 0;
		constexpr auto mem_high_buf = mem_low_buf + mem_low_size;

		constexpr auto script_mem_low_buf = mem_high_buf + mem_high_size;
		constexpr auto script_mem_high_buf = script_mem_low_buf + script_mem_low_size;

		constexpr auto phys_mem_low_buf = script_mem_high_buf + script_mem_high_size;
		constexpr auto phys_mem_high_buf = phys_mem_low_buf + phys_mem_low_size;

		constexpr auto stream_mem_size = 0x2000000ui64;

		// the reserved block, for the usage line (v25: the script pools live inside it)
		unsigned char* g_pmem_base = nullptr;

		void pmem_init()
		{
			const auto size = pmem_alloc_size;
			const auto allocated_buffer = VirtualAlloc(NULL, size, MEM_RESERVE, PAGE_READWRITE);
			auto buffer = reinterpret_cast<unsigned char*>(allocated_buffer);
			g_pmem_base = buffer;
			*game::pmem_size = size;
			*game::pmem_buffer = buffer;

			memset(game::g_mem, 0, sizeof(*game::g_mem));

			game::g_mem->prim[game::PHYS_ALLOC_LOW].buf = buffer + mem_low_buf;
			game::g_mem->prim[game::PHYS_ALLOC_LOW].pos = mem_low_size;
			game::g_mem->prim[game::PHYS_ALLOC_HIGH].buf = buffer + mem_high_buf;
			game::g_mem->prim[game::PHYS_ALLOC_HIGH].pos = mem_high_size;

			game::g_mem->prim[game::PHYS_ALLOC_LOW].unk1 = 0;
			game::g_mem->prim[game::PHYS_ALLOC_HIGH].unk1 = 0;

			memset(game::g_scriptmem, 0, sizeof(*game::g_scriptmem));

			game::g_scriptmem->prim[game::PHYS_ALLOC_LOW].buf = buffer + script_mem_low_buf;
			game::g_scriptmem->prim[game::PHYS_ALLOC_LOW].pos = script_mem_low_size;
			game::g_scriptmem->prim[game::PHYS_ALLOC_HIGH].buf = buffer + script_mem_high_buf;
			game::g_scriptmem->prim[game::PHYS_ALLOC_HIGH].pos = script_mem_high_size;

			game::g_scriptmem->prim[game::PHYS_ALLOC_LOW].unk1 = 0;
			game::g_scriptmem->prim[game::PHYS_ALLOC_HIGH].unk1 = 0;

			memset(game::g_physmem, 0, sizeof(*game::g_physmem));

			game::g_physmem->prim[game::PHYS_ALLOC_LOW].buf = buffer + phys_mem_low_buf;
			game::g_physmem->prim[game::PHYS_ALLOC_LOW].pos = phys_mem_low_size;
			game::g_physmem->prim[game::PHYS_ALLOC_HIGH].buf = buffer + phys_mem_high_buf;
			game::g_physmem->prim[game::PHYS_ALLOC_HIGH].pos = phys_mem_high_size;

			game::g_physmem->prim[game::PHYS_ALLOC_LOW].unk1 = 2;
			game::g_physmem->prim[game::PHYS_ALLOC_HIGH].unk1 = 2;

			*game::stream_size = stream_mem_size;
			*game::stream_buffer = reinterpret_cast<unsigned char*>(VirtualAlloc(NULL, *game::stream_size, MEM_COMMIT, PAGE_READWRITE));
		}

		void pmem_init_stub()
		{
			// call our own init
			pmem_init();

			const auto script_mem_size = script_mem_low_size + script_mem_high_size;
			utils::hook::set<uint32_t>(0x5A5582_b, static_cast<uint32_t>(script_mem_size));
		}
	}

	namespace
	{
		// N9-2: the zone loader's block allocations (address + size) are the missing half of
		// the image trace: a NULL pixel base means the block an image's pixels live in was
		// not there (or was reused) when the texture was created.
		utils::hook::detour pmem_alloc_hook;
		utils::hook::detour pmem_pop_hook;

		char* pmem_alloc_stub(const size_t size, unsigned int alignment, unsigned int type,
			game::PMem_Source source)
		{
			// v19 point 1: a request that cannot fit is logged BEFORE the original call - the engine's
			// out-of-memory path then shows a box (fatal_box.cpp logs it and, in a test run, exits with
			// a code). size / alignment / type / pool limit / open zone are what the report needs.
			if (size >= 4 * 1024 * 1024)
			{
				console::info("[pmem] big request size=%zu align=%u type=%u pool=%llu zone=%s\n", size,
					alignment, type, static_cast<unsigned long long>(*game::pmem_size),
					fastfiles::get_current_fastfile().c_str());
			}

			const auto result = pmem_alloc_hook.invoke<char*>(size, alignment, type, source);

			if (!result)
			{
				console::error("[pmem] allocation FAILED size=%zu align=%u type=%u pool=%llu zone=%s\n",
					size, alignment, type, static_cast<unsigned long long>(*game::pmem_size),
					fastfiles::get_current_fastfile().c_str());
			}
			if (load_timing::trace_enabled() &&
				(size >= 0x10000 || source == game::PMEM_SOURCE_DATABASE))
			{
				load_timing::trace("pmem   alloc=%p size=%zu align=%u type=%u source=%d zone=%s",
					result, size, alignment, type, static_cast<int>(source),
					fastfiles::get_current_fastfile().c_str());
			}
			return result;
		}

		void pmem_pop_stub(char* buf, const size_t size, unsigned int alignment, unsigned int type,
			game::PMem_Source source)
		{
			pmem_pop_hook.invoke<void>(buf, size, alignment, type, source);
			if (load_timing::trace_enabled() && size >= 0x10000)
			{
				load_timing::trace("pmem   pop   buf=%p size=%zu source=%d zone=%s",
					buf, size, static_cast<int>(source), fastfiles::get_current_fastfile().c_str());
			}
		}

		utils::hook::detour transient_pool_init_hook;

		// Z4: -mwx-viewweap6 (diagnostic) kept the stock 6 slots; the A/B showed the slot count is not
		// the cause of the slow view-model loads, so the OOM-1 raise stays unconditional again.
		unsigned char transient_pool_init_stub(const char* name, unsigned int slots)
		{
			if (name != nullptr && strcmp(name, "mp_viewweap") == 0 && slots < 16)
			{
				slots = 16;
			}
			return transient_pool_init_hook.invoke<unsigned char>(name, slots);
		}

		// OOM-1 (diagnostic, -trace-valloc): name the code behind every large private commit
		// (>= 8 MB). A menu session commits ~13 GB, most of it 32 MB blocks that stay zero.
		utils::hook::detour virtual_alloc_hook;
		thread_local bool in_valloc_trace = false;

		std::string describe_address(void* address)
		{
			HMODULE module{};
			if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
				static_cast<const char*>(address), &module) || !module)
			{
				return utils::string::va("%p", address);
			}
			char path[MAX_PATH]{};
			GetModuleFileNameA(module, path, sizeof(path));
			const auto* name = strrchr(path, '\\');
			return utils::string::va("%s+0x%llX", name ? name + 1 : path,
				static_cast<unsigned long long>(static_cast<const char*>(address) - reinterpret_cast<const char*>(module)));
		}

		LPVOID WINAPI virtual_alloc_stub(LPVOID address, const SIZE_T size, const DWORD type, const DWORD protect)
		{
			const auto result = virtual_alloc_hook.invoke<LPVOID>(address, size, type, protect);
			const auto error = GetLastError();
			if (in_valloc_trace || (type & MEM_COMMIT) == 0 || (size < 8 * 1024 * 1024 && result))
			{
				return result;
			}

			in_valloc_trace = true;
			void* frames[10]{};
			const auto count = RtlCaptureStackBackTrace(1, 10, frames, nullptr);
			std::string stack;
			for (USHORT i = 0; i < count; ++i)
			{
				stack += (i ? " < " : "") + describe_address(frames[i]);
			}
			load_timing::log_line(utils::string::va("[valloc] commit %zu KB at %p -> %p error %lu prot 0x%X: %s",
				size >> 10, address, result, result ? 0ul : error, protect, stack.data()));
			in_valloc_trace = false;
			SetLastError(error);
			return result;
		}


		// N24 (4 Dec 2026, diagnostic): ntdll!NtAllocateVirtualMemory catches the commits that
		// bypass kernelbase (the 32 MB blocks of the display driver). Installed late, by the console
		// command `mwx_trace_ntalloc` (an early ntdll hook broke startup), logs commits >= 4 MB.
		utils::hook::detour nt_alloc_hook;
		thread_local bool in_nt_trace = false;

		LONG NTAPI nt_alloc_stub(HANDLE process, PVOID* base, ULONG_PTR zero_bits, PSIZE_T size,
			ULONG type, ULONG protect)
		{
			const auto requested = size ? *size : 0;
			const auto status = nt_alloc_hook.invoke<LONG>(process, base, zero_bits, size, type, protect);
			if (in_nt_trace || (type & MEM_COMMIT) == 0 || requested < 4 * 1024 * 1024)
			{
				return status;
			}

			in_nt_trace = true;
			void* frames[16]{};
			const auto count = RtlCaptureStackBackTrace(1, 16, frames, nullptr);
			std::string stack;
			for (USHORT i = 0; i < count; ++i)
			{
				stack += (i ? " < " : "") + describe_address(frames[i]);
			}
			load_timing::log_line(utils::string::va("[ntalloc] commit %zu KB type 0x%X prot 0x%X -> %p status 0x%X: %s",
				requested >> 10, type, protect, base ? *base : nullptr, static_cast<unsigned>(status), stack.data()));
			in_nt_trace = false;
			return status;
		}


		// N24 (diagnostic): the driver's 32 MB blocks are created by dxgkrnl, not through ntdll in this
		// process. Count gdi32 D3DKMTCreateAllocation(2) calls per caller stack; `mwx_trace_kmt_dump` logs them.
		utils::hook::detour kmt_alloc_hook;
		utils::hook::detour kmt_alloc2_hook;
		std::mutex kmt_mutex;
		std::unordered_map<std::string, int> kmt_stacks;
		thread_local bool in_kmt_trace = false;

		void record_kmt(const char* which)
		{
			if (in_kmt_trace)
			{
				return;
			}
			in_kmt_trace = true;
			void* frames[14]{};
			const auto count = RtlCaptureStackBackTrace(2, 14, frames, nullptr);
			std::string stack = which;
			for (USHORT i = 0; i < count; ++i)
			{
				stack += " < " + describe_address(frames[i]);
			}
			{
				std::lock_guard _(kmt_mutex);
				++kmt_stacks[stack];
			}
			in_kmt_trace = false;
		}

		LONG APIENTRY kmt_alloc_stub(void* data)
		{
			record_kmt("CreateAllocation");
			return kmt_alloc_hook.invoke<LONG>(data);
		}

		LONG APIENTRY kmt_alloc2_stub(void* data)
		{
			record_kmt("CreateAllocation2");
			return kmt_alloc2_hook.invoke<LONG>(data);
		}

		int out_of_memory_text_stub(char* dest, int size, const char* fmt, ...)
		{
			fmt = "%s (%d)\n\n"
				"Disable shader caching, lower graphic settings, free up RAM, or update your GPU drivers.\n\n";

			char buffer[2048];

			{
				va_list ap;
				va_start(ap, fmt);

				vsnprintf_s(buffer, sizeof(buffer), _TRUNCATE, fmt, ap);

				va_end(ap);
			}

			return utils::hook::invoke<int>(0x5AF0F0_b, dest, size, "%s", buffer);
		}

		// QUEUE-19 part M1 (N24, 4 Dec): a 16 GB PC needs a system-managed page file - the game
		// commits ~15.6 GB in a match on top of Windows. Read the configuration (not the commit
		// limit: a system-managed file grows on demand, so its initial limit is low by design),
		// log it and show one plain message per install. Never a hard stop; tests/dedi never block.
		std::string read_paging_files(bool& ok)
		{
			ok = false;
			// HKLM\...\Memory Management\PagingFiles (REG_MULTI_SZ): one entry per page file,
			// "path [initial_mb max_mb]"; an entry without numbers (or 0 0) is system managed.
			wchar_t buffer[4096]{};
			DWORD size = sizeof(buffer);
			if (RegGetValueW(HKEY_LOCAL_MACHINE,
				L"SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Memory Management",
				L"PagingFiles", RRF_RT_REG_MULTI_SZ, nullptr, buffer, &size) != ERROR_SUCCESS)
			{
				return "";
			}
			ok = true;

			std::string text;
			const auto chars = size / sizeof(wchar_t);
			for (DWORD i = 0; i < chars; ++i)
			{
				const auto c = buffer[i];
				if (c == L'\0')
				{
					text += ';';
					continue;
				}
				text += c < 128 ? static_cast<char>(c) : '?';
			}
			while (!text.empty() && text.back() == ';')
			{
				text.pop_back();
			}
			return text;
		}

		struct pagefile_state
		{
			bool any = false;
			bool system_managed = false;
			unsigned long long fixed_max_mb = 0;
		};

		pagefile_state parse_paging_files(const std::string& raw)
		{
			pagefile_state state;
			size_t start = 0;
			while (start < raw.size())
			{
				auto end = raw.find(';', start);
				if (end == std::string::npos)
				{
					end = raw.size();
				}
				auto entry = raw.substr(start, end - start);
				start = end + 1;
				while (!entry.empty() && entry.front() == ' ') entry.erase(entry.begin());
				while (!entry.empty() && entry.back() == ' ') entry.pop_back();
				if (entry.empty())
				{
					continue;
				}
				state.any = true;

				unsigned long long numbers[2] = {0, 0};
				auto count = 0;
				auto pos = entry.find(' ');
				while (pos != std::string::npos && count < 2)
				{
					const auto next = entry.find(' ', pos + 1);
					const auto token = entry.substr(pos + 1,
						(next == std::string::npos ? entry.size() : next) - pos - 1);
					if (!token.empty())
					{
						try
						{
							numbers[count] = std::stoull(token);
							++count;
						}
						catch (...)
						{
							break;
						}
					}
					pos = next;
				}

				if (count == 0 || (numbers[0] == 0 && numbers[1] == 0) || count < 2)
				{
					// no numbers, "0 0" or no maximum: Windows may grow it
					state.system_managed = true;
					continue;
				}
				state.fixed_max_mb += numbers[1];
			}
			return state;
		}

		void memory_advice()
		{
			MEMORYSTATUSEX status{};
			status.dwLength = sizeof(status);
			if (!GlobalMemoryStatusEx(&status))
			{
				return;
			}

			constexpr auto gb = 1024.0 * 1024.0 * 1024.0;
			auto ram = status.ullTotalPhys / gb;
			const auto limit = status.ullTotalPageFile / gb;
			const auto free = status.ullAvailPageFile / gb;

			const auto* command_line = GetCommandLineW();
			const auto has = [command_line](const wchar_t* flag)
			{
				return command_line != nullptr &&
					std::wstring_view(command_line).find(flag) != std::wstring_view::npos;
			};
			std::string command_line_narrow;
			if (command_line != nullptr)
			{
				for (const auto* p = command_line; *p; ++p)
				{
					command_line_narrow += *p < 128 ? static_cast<char>(*p) : '?';
				}
			}
			const auto is_test = has(L"-mwx-test");

			bool registry_ok = false;
			auto raw = read_paging_files(registry_ok);

			// QUEUE-19 Mb: -memory-advice-test=<RAM GB>,<PagingFiles string> (quote the value: the
			// page-file string contains spaces, e.g. -memory-advice-test="16,C:\pagefile.sys 1024
			// 2048") feeds a fake RAM size and page-file string into the SAME decision - no forced
			// branch - so the warning rules themselves are what gets tested.
			bool test_override = false;
			if (command_line != nullptr)
			{
				const std::wstring_view line(command_line);
				const auto flag = line.find(L"-memory-advice-test");
				if (flag != std::wstring_view::npos)
				{
					test_override = true;
					std::wstring value = L"16,C:\\pagefile.sys 1024 2048";
					const auto at = flag + wcslen(L"-memory-advice-test");
					if (at < line.size() && line[at] == '=')
					{
						auto start = at + 1;
						const bool quoted = start < line.size() && line[start] == '"';
						if (quoted)
						{
							++start;
							const auto end = line.find('"', start);
							value = std::wstring(line.substr(start, end == std::wstring_view::npos ? std::wstring_view::npos : end - start));
						}
						else
						{
							auto end = line.find(' ', start);
							value = std::wstring(line.substr(start, end == std::wstring_view::npos ? std::wstring_view::npos : end - start));
						}
					}

					const auto comma = value.find(',');
					if (comma != std::wstring::npos)
					{
						ram = std::wcstod(value.substr(0, comma).c_str(), nullptr);
						std::string page_files;
						for (const auto* p = value.c_str() + comma + 1; *p; ++p)
						{
							page_files += *p < 128 ? static_cast<char>(*p) : '?';
						}
						raw = page_files;
					}
				}
			}

			const auto state = parse_paging_files(raw);
			const auto committed_gb = ram + static_cast<double>(state.fixed_max_mb) / 1024.0;
			// QUEUE-19 I4: no page file is only a problem on a small-RAM PC (a 32/64 GB PC with the
			// page file off has plenty of commit); a failed registry read is logged, not warned.
			const auto warn = (!state.any && ram < 24.0) || (!state.system_managed && committed_gb < 24.0);

			load_timing::log_line(utils::string::va(
				"[memory] RAM %.1f GB, commit limit %.1f GB, free commit %.1f GB, pagefile \"%s\" -> %s, cmd \"%s\"",
				ram, limit, free, raw.c_str(),
				test_override ? (warn ? "test warning" : "test ok")
				              : (!registry_ok ? "registry read failed, no advice" : (warn ? "warning" : "ok")),
				command_line_narrow.c_str()));

			if ((!warn && registry_ok) || (!test_override && !registry_ok) || game::environment::is_dedi())
			{
				return;
			}

			// QUEUE-19 I3: the test override must not touch the real "already warned" flag, or a
			// test run on a shared install silences the next real warning.
			const std::string flag = "players2\\mwx-pagefile-warned";
			if (!test_override && utils::io::file_exists(flag))
			{
				return;
			}
			// a test run (the runners pass -mwx-test) must never block on the message box; the
			// -memory-advice-test override is the one exception (it exists to show it)
			if (is_test && !test_override)
			{
				return;
			}

			// QUEUE-19 I3: never write the real flag from a test override.
			if (!test_override)
			{
				utils::io::write_file(flag, "shown");
			}

			const std::string text =
				"HMW needs about 16 GB of virtual memory. Set the Windows page file to "
				"'System managed' (or at least 16 GB) and lower texture quality one step on 16 GB PCs.";

			load_timing::log_line(utils::string::va(
				"[memory] warning: %s (RAM %.1f GB + page file %.1f GB) - system-managed page file "
				"recommended", state.any ? "fixed page file too small" : "no page file",
				ram, static_cast<double>(state.fixed_max_mb) / 1024.0));

			// the box must not block the game loop (the hang watchdog would see a stall)
			std::thread([text]
			{
				MessageBoxA(nullptr, text.c_str(), "Modern Warfare Remastered - memory",
					MB_OK | MB_ICONWARNING | MB_TOPMOST);
			}).detach();
		}
	}

	// 7 Dec (splitscreen): how much commit a new process can still get. The free commit alone is
	// too low with a system-managed page file - Windows grows the file on demand (up to 3x RAM,
	// bounded by the free disk), so two clients run fine even when the initial free commit is low.
	double commit_headroom_gb()
	{
		MEMORYSTATUSEX status{};
		status.dwLength = sizeof(status);
		if (!GlobalMemoryStatusEx(&status))
		{
			return 1000.0;
		}

		constexpr auto gb = 1024.0 * 1024.0 * 1024.0;
		const auto ram = status.ullTotalPhys / gb;
		const auto limit = status.ullTotalPageFile / gb;
		auto headroom = status.ullAvailPageFile / gb;

		bool registry_ok = false;
		const auto state = parse_paging_files(read_paging_files(registry_ok));
		if (registry_ok && state.system_managed)
		{
			char windows_dir[MAX_PATH]{};
			GetWindowsDirectoryA(windows_dir, sizeof(windows_dir));
			const std::string root = std::string(windows_dir).substr(0, 3);

			ULARGE_INTEGER free_bytes{};
			const auto disk_free = GetDiskFreeSpaceExA(root.data(), &free_bytes, nullptr, nullptr)
				? free_bytes.QuadPart / gb : 0.0;

			const auto max_limit = ram + 3.0 * ram;
			const auto growth = std::max(0.0, std::min(max_limit - limit, disk_free - 2.0));
			headroom += growth;
		}

		return headroom;
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			// patch PMem_Init, so we can use whatever memory size we want
			utils::hook::call(0x15C4D6_b, pmem_init_stub);

			// Com_sprintf for "Out of memory. You are probably low on disk space."
			utils::hook::call(0x1D8E09_b, out_of_memory_text_stub);

			// N9-2: trace the zone loader's block allocations/frees (only when
			// mwx_image_trace is on; the dvar check is one hash lookup otherwise).
			pmem_alloc_hook.create(0x5A4DC0_b, pmem_alloc_stub);
			pmem_pop_hook.create(0x5A5700_b, pmem_pop_stub);

			// OOM-1 (3 Dec 2026): "Out of memory (29)" in Create-a-Class was not a memory shortage
			// (system commit 32 of 46 GB). The engine streams each previewed weapon's view model
			// into the transient pool mp_viewweap, created at game+0x74451 (via game+0x74100) with 6 slots of 7.1 MB.
			// Switching weapons faster than a view-model zone loads (~3 s) fills all 6; the next
			// zone gets slot 0xFFFF, the loader computes its address from it anyway (game+0x744A0),
			// VirtualAlloc refuses that address (error 487) and PMem reports code 29. Reproduced at
			// mp_vm_junsnp_base_tr in the preview pass. 16 slots: the global slot table has room
			// for 294 (150 used), and 10 more slots cost 72 MB of the reserved physical pool.
			transient_pool_init_hook.create(0x74100_b, transient_pool_init_stub);



			// QUEUE-19 I1 (premerge): the N24 trace commands are dev tools - register them only in a test
// run (q19-mem predates test_mode.hpp, so the -mwx-test flag is checked directly), and never
// create a hook whose export is missing.
			const auto* memory_command_line = GetCommandLineW();
			const bool memory_test_run = memory_command_line != nullptr &&
				std::wstring_view(memory_command_line).find(L"-mwx-test") != std::wstring_view::npos;
			if (memory_test_run)
			{
				command::add("mwx_trace_kmt", []
				{
					if (!kmt_alloc_hook.get_original())
					{
						const auto gdi = GetModuleHandleA("gdi32.dll");
						const auto create = gdi != nullptr ? GetProcAddress(gdi, "D3DKMTCreateAllocation") : nullptr;
						const auto create2 = gdi != nullptr ? GetProcAddress(gdi, "D3DKMTCreateAllocation2") : nullptr;
						if (create == nullptr)
						{
							load_timing::log_line("[kmt] D3DKMTCreateAllocation export missing, not hooking");
							return;
						}
						kmt_alloc_hook.create(create, kmt_alloc_stub);
						if (create2 != nullptr)
						{
							kmt_alloc2_hook.create(create2, kmt_alloc2_stub);
						}
						load_timing::log_line("[kmt] trace installed");
					}
				});
				command::add("mwx_trace_kmt_dump", []
				{
					std::lock_guard _(kmt_mutex);
					for (const auto& [stack, n] : kmt_stacks)
					{
						load_timing::log_line(utils::string::va("[kmt] %d x %s", n, stack.data()));
					}
					kmt_stacks.clear();
				});

				command::add("mwx_trace_ntalloc", []
				{
					if (!nt_alloc_hook.get_original())
					{
						const auto nt = GetModuleHandleA("ntdll.dll");
						const auto allocate = nt != nullptr ? GetProcAddress(nt, "NtAllocateVirtualMemory") : nullptr;
						if (allocate == nullptr)
						{
							load_timing::log_line("[ntalloc] NtAllocateVirtualMemory export missing, not hooking");
							return;
						}
						nt_alloc_hook.create(allocate, nt_alloc_stub);
						load_timing::log_line("[ntalloc] trace installed");
					}
				});
			}

			if (utils::flags::has_flag("trace-valloc"))
			{
				virtual_alloc_hook.create(
					GetProcAddress(GetModuleHandleA("kernelbase.dll"), "VirtualAlloc"), virtual_alloc_stub);
			}

			// QUEUE-19 M1: after the game is up, log the commit numbers and warn once per install.
			scheduler::once([]()
			{
				memory_advice();
			}, scheduler::pipeline::main, std::chrono::seconds(5));
		}
	};
	// v25 (REPLY-CRASH-10): a GSC far call carries a 3 byte offset (max 16.78 MB from the start of
	// the script memory), and our own script chunk is taken from the TOP of the high pool. This line
	// says where the chunk starts and how far the engine has allocated into it - one line per level
	// start in mwx-logs\load_times.log, so a level that creeps towards the limit is visible.
	void log_zone_memory(const char* when)
	{
		const auto print = [when](const char* pool, const game::PhysicalMemory* memory)
		{
			for (auto i = 0; i < 2; ++i)
			{
				const auto& prim = memory->prim[i];
				std::string line = utils::string::va("[zone memory] %s %s %s (%.0f MB):", when, pool, i ? "high" : "low",
					static_cast<double>(prim.pos) / 1048576.0);
				const auto count = std::min(prim.allocListCount, 32u);
				for (auto n = 0u; n < count; ++n)
				{
					// +0x10 = the end of this entry, +0x18 = the end of its committed pages
					const auto* entry = reinterpret_cast<const char*>(&prim.allocList[n]);
					const auto end = *reinterpret_cast<const std::uint64_t*>(entry + 0x10);
					const auto* base = prim.buf;
					line += utils::string::va(" %s@%.0f", prim.allocList[n].name ? prim.allocList[n].name : "(free)",
						static_cast<double>(end - reinterpret_cast<std::uint64_t>(base)) / 1048576.0);
				}
				load_timing::log_line(line);
			}
		};
		print("mem", game::g_mem);
		print("phys", game::g_physmem);
	}

	void log_script_memory(const char* when)
	{
		if (!g_pmem_base || !game::g_scriptmem)
		{
			return;
		}

		const auto& low = game::g_scriptmem->prim[game::PHYS_ALLOC_LOW];
		const auto& high = game::g_scriptmem->prim[game::PHYS_ALLOC_HIGH];

		const auto base = [&](const game::PhysicalMemoryPrim& pool) -> unsigned __int64
		{
			return pool.buf ? static_cast<unsigned __int64>(pool.buf - g_pmem_base) : 0;
		};

		const auto highest = [&](const game::PhysicalMemoryPrim& pool) -> unsigned __int64
		{
			unsigned __int64 top = 0;
			const auto count = std::min<unsigned int>(pool.allocListCount, 32);
			for (unsigned int i = 0; i < count; i++)
			{
				top = std::max<unsigned __int64>(top, pool.allocList[i].pos);
			}
			return top;
		};

		const auto low_start = base(low);
		const auto high_start = base(high);
		const auto low_top = low_start + highest(low);
		const auto high_top = high_start + highest(high);
		const auto chunk_start = high_start + script_mem_high_size - custom_script_mem_size;
		const auto limit = script_mem_custom_start + custom_script_mem_size;

		console::info("[script] %s: low %.1f MB (top %.2f MB, %u allocs), high %.1f MB (top %.2f MB, "
			"%u allocs), our chunk at %.2f MB, highest offset %.2f of %.2f MB\n",
			when,
			static_cast<double>(low.pos) / (1024.0 * 1024.0),
			static_cast<double>(std::max(low_top, highest(low))) / (1024.0 * 1024.0),
			low.allocListCount,
			static_cast<double>(high.pos) / (1024.0 * 1024.0),
			static_cast<double>(std::max(high_top, highest(high))) / (1024.0 * 1024.0),
			high.allocListCount,
			static_cast<double>(chunk_start) / (1024.0 * 1024.0),
			static_cast<double>(std::max(high_top, low_top)) / (1024.0 * 1024.0),
			static_cast<double>(limit) / (1024.0 * 1024.0));
	}
}

REGISTER_COMPONENT(memory::component)