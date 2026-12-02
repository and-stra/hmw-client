#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include <utils/flags.hpp>

// STAB-0 / N13: keep the GPU user-mode driver mapped for the whole process lifetime.
//
// Evidence (2 Dec 2026): in every client dump the NVIDIA user-mode driver (nvwgf2umx,
// nvldumdx, nvgpucomp64, NvMemMapStoragex) is in the "unloaded modules" list and loaded again
// at the same base - during startup a D3D device is created and released, which unloads the
// driver, and the game's device loads it again. Driver worker threads and hook trampolines from
// the first load can outlive that unload:
//  - N13: 5 crashes `OpenAdapter10+0x2BF1B` on a thread with no frames left (16:31-16:40);
//  - the early-init crash: a DEP execute fault at 0x3bf36ae2 (outside every module) while
//    d3d11/dxgi are loaded and the NVIDIA driver is not (WER BEX64, 2/30 cold starts).
// RivaTuner (RTSSHooks64) stays injected (the user needs it), which makes extra devices more
// likely. Pinning the driver DLLs the moment they load makes the unload a no-op: the code
// stays valid for any thread or hook that still points into it. Memory cost: the driver stays
// mapped, which it is anyway once the game's device exists.
//
// `-no-driver-pin` turns it off (A/B tests). Every load/unload of a graphics DLL is written to
// mwx-logs\driver_modules.log either way.

namespace driver_guard
{
	namespace
	{
		struct unicode_string
		{
			USHORT length;
			USHORT maximum_length;
			PWSTR buffer;
		};

		struct dll_notification_data
		{
			ULONG flags;
			const unicode_string* full_dll_name;
			const unicode_string* base_dll_name;
			PVOID dll_base;
			ULONG size_of_image;
		};

		constexpr ULONG reason_loaded = 1;
		constexpr ULONG reason_unloaded = 2;

		using notification_function = VOID(NTAPI*)(ULONG reason, const dll_notification_data* data, PVOID context);
		using register_notification = LONG(NTAPI*)(ULONG flags, notification_function fn, PVOID context, PVOID* cookie);
		using add_ref_dll = LONG(NTAPI*)(ULONG flags, PVOID dll_base);

		constexpr ULONG ldr_addref_dll_pin = 1;

		add_ref_dll ldr_add_ref_dll{};
		HANDLE log_file = INVALID_HANDLE_VALUE;
		bool pin_enabled = true;
		LARGE_INTEGER start_counter{};
		LARGE_INTEGER counter_frequency{};

		// graphics user-mode drivers and the D3D runtime (lower case, prefix match)
		constexpr const wchar_t* watched_prefixes[] =
		{
			L"nvwgf2um", L"nvldumd", L"nvgpucomp", L"nvmemmapstorage", L"nvapi", L"nvppex",
			L"amdxx", L"atidxx", L"amdxc", L"igd10iumd", L"igd12umd", L"igdumdim",
			L"d3d11", L"dxgi", L"dxcore", L"rtsshooks", L"gameoverlayrenderer",
		};

		// the ones that are pinned (the drivers, not the runtime or the overlays)
		constexpr const wchar_t* pinned_prefixes[] =
		{
			L"nvwgf2um", L"nvldumd", L"nvgpucomp", L"nvmemmapstorage",
			L"amdxx", L"atidxx", L"amdxc", L"igd10iumd", L"igd12umd", L"igdumdim",
		};

		bool has_prefix(const unicode_string* name, const wchar_t* prefix)
		{
			if (!name || !name->buffer)
			{
				return false;
			}

			const auto count = name->length / sizeof(wchar_t);
			for (size_t i = 0; prefix[i]; ++i)
			{
				if (i >= count || towlower(name->buffer[i]) != prefix[i])
				{
					return false;
				}
			}

			return true;
		}

		template <size_t N>
		bool matches(const unicode_string* name, const wchar_t* const (&prefixes)[N])
		{
			for (const auto* prefix : prefixes)
			{
				if (has_prefix(name, prefix))
				{
					return true;
				}
			}

			return false;
		}

		// Runs under the loader lock: no allocation-heavy code, no DLL loads, plain WriteFile.
		void write_line(const char* event, const unicode_string* name, PVOID base, const char* extra)
		{
			if (log_file == INVALID_HANDLE_VALUE)
			{
				return;
			}

			LARGE_INTEGER now{};
			QueryPerformanceCounter(&now);
			const auto ms = counter_frequency.QuadPart
				? static_cast<double>(now.QuadPart - start_counter.QuadPart) * 1000.0 / static_cast<double>(counter_frequency.QuadPart)
				: 0.0;

			char module_name[128]{};
			if (name && name->buffer)
			{
				const auto count = std::min<size_t>(name->length / sizeof(wchar_t), sizeof(module_name) - 1);
				for (size_t i = 0; i < count; ++i)
				{
					const auto c = name->buffer[i];
					module_name[i] = c < 128 ? static_cast<char>(c) : '?';
				}
			}

			char line[512]{};
			const auto length = _snprintf_s(line, sizeof(line), _TRUNCATE, "%10.2f ms tid=%5lu %-8s %-28s base=%p %s\r\n",
				ms, GetCurrentThreadId(), event, module_name, base, extra ? extra : "");
			if (length > 0)
			{
				DWORD written{};
				WriteFile(log_file, line, static_cast<DWORD>(length), &written, nullptr);
			}
		}

		VOID NTAPI on_dll_notification(const ULONG reason, const dll_notification_data* data, PVOID)
		{
			if (!data || !matches(data->base_dll_name, watched_prefixes))
			{
				return;
			}

			if (reason == reason_loaded)
			{
				const char* extra = "";
				if (pin_enabled && ldr_add_ref_dll && matches(data->base_dll_name, pinned_prefixes))
				{
					extra = ldr_add_ref_dll(ldr_addref_dll_pin, data->dll_base) >= 0 ? "pinned" : "PIN FAILED";
				}

				write_line("load", data->base_dll_name, data->dll_base, extra);
			}
			else if (reason == reason_unloaded)
			{
				write_line("unload", data->base_dll_name, data->dll_base, "");
			}
		}

		void open_log()
		{
			CreateDirectoryA("mwx-logs", nullptr);
			log_file = CreateFileA("mwx-logs\\driver_modules.log", FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
				nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);

			if (log_file != INVALID_HANDLE_VALUE)
			{
				char header[160]{};
				const auto length = _snprintf_s(header, sizeof(header), _TRUNCATE,
					"---- pid %lu, driver pin %s ----\r\n", GetCurrentProcessId(), pin_enabled ? "on" : "off");
				DWORD written{};
				WriteFile(log_file, header, static_cast<DWORD>(length), &written, nullptr);
			}
		}

		// Drivers that are already mapped when the notification is registered are pinned here.
		void pin_loaded_drivers()
		{
			if (!pin_enabled)
			{
				return;
			}

			constexpr const wchar_t* already_loaded[] =
			{
				L"nvwgf2umx.dll", L"nvldumdx.dll", L"nvgpucomp64.dll", L"amdxx64.dll", L"atidxx64.dll",
			};

			for (const auto* name : already_loaded)
			{
				HMODULE module{};
				if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN, name, &module))
				{
					const unicode_string text{static_cast<USHORT>(wcslen(name) * sizeof(wchar_t)),
						static_cast<USHORT>(wcslen(name) * sizeof(wchar_t)), const_cast<PWSTR>(name)};
					write_line("present", &text, module, "pinned");
				}
			}
		}
	}

	class component final : public component_interface
	{
	public:
		component()
		{
			// Registered at static init, before main(), the game binary and any D3D device.
			QueryPerformanceFrequency(&counter_frequency);
			QueryPerformanceCounter(&start_counter);

			pin_enabled = !utils::flags::has_flag("no-driver-pin");
			open_log();

			const auto ntdll = GetModuleHandleA("ntdll.dll");
			if (!ntdll)
			{
				return;
			}

			ldr_add_ref_dll = reinterpret_cast<add_ref_dll>(GetProcAddress(ntdll, "LdrAddRefDll"));
			const auto register_fn = reinterpret_cast<register_notification>(
				GetProcAddress(ntdll, "LdrRegisterDllNotification"));

			if (register_fn)
			{
				PVOID cookie{};
				register_fn(0, on_dll_notification, nullptr, &cookie);
			}

			pin_loaded_drivers();
		}
	};
}

REGISTER_COMPONENT(driver_guard::component)
