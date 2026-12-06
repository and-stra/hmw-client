#include <std_include.hpp>
#include "loader/loader.hpp"
#include "loader/component_loader.hpp"
#include "game/game.hpp"
#include "mcp.hpp"
#include "repack.hpp"
#include "component/load_timing.hpp"

#include <utils/flags.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>
#include <utils/properties.hpp>

DECLSPEC_NORETURN void WINAPI exit_hook(const int code)
{
	component_loader::pre_destroy();
	exit(code);
}

BOOL WINAPI system_parameters_info_a(const UINT uiAction, const UINT uiParam, const PVOID pvParam, const UINT fWinIni)
{
	component_loader::post_unpack();
	return SystemParametersInfoA(uiAction, uiParam, pvParam, fWinIni);
}

launcher::mode detect_mode_from_arguments()
{
	if (utils::flags::has_flag("dedicated"))
	{
		return launcher::mode::server;
	}

	return launcher::mode::multiplayer;
}

void apply_aslr_patch(std::string* data)
{
	// mp binary, sp binary
	if (data->size() != 0x1B97788 && data->size() != 0x1346D88)
	{
		throw std::runtime_error("File size mismatch, bad game files");
	}

	auto* dos_header = reinterpret_cast<PIMAGE_DOS_HEADER>(&data->at(0));
	auto* nt_headers = reinterpret_cast<PIMAGE_NT_HEADERS>(&data->at(dos_header->e_lfanew));
	auto* optional_header = &nt_headers->OptionalHeader;

	if (optional_header->DllCharacteristics & IMAGE_DLLCHARACTERISTICS_DYNAMIC_BASE)
	{
		optional_header->DllCharacteristics &= ~(IMAGE_DLLCHARACTERISTICS_DYNAMIC_BASE);
	}
}

void get_aslr_patched_binary(std::string* binary, std::string* data)
{
	const auto patched_binary = (utils::properties::get_appdata_path() / "bin" / *binary).generic_string();

	try
	{
		apply_aslr_patch(data);
		// UPSTREAM 4e81400: re-read a stale patched binary (a game update changes the RVA); only
		// write when the content differs, not only when the file is missing
		std::string cached_data{};
		if ((!utils::io::read_file(patched_binary, &cached_data) || cached_data != *data)
			&& !utils::io::write_file(patched_binary, *data, false))
		{
			throw std::runtime_error("Could not write file");
		}
	}
	catch (const std::exception& e)
	{
		throw std::runtime_error(
			utils::string::va("Could not create aslr patched binary for %s! %s", 
				binary->data(), e.what())
		);
	}

	*binary = patched_binary;
}

FARPROC load_binary(const launcher::mode mode, uint64_t* base_address)
{
	loader loader;
	utils::nt::library self;

	loader.set_import_resolver([self](const std::string& library, const std::string& function) -> void*
	{
		if (library == "steam_api64.dll"
			&& function != "SteamAPI_GetSteamInstallPath") // Arxan requires one valid steam api import - maybe SteamAPI_Shutdown is better?
		{
			return self.get_proc<FARPROC>(function);
		}
		else if (function == "ExitProcess")
		{
			return exit_hook;
		}
		else if (function == "SystemParametersInfoA")
		{
			return system_parameters_info_a;
		}

		return component_loader::load_import(library, function);
	});

	std::string binary;
	switch (mode)
	{
	case launcher::mode::server:
	case launcher::mode::multiplayer:
		binary = "h1_mp64_ship.exe";
		break;
	case launcher::mode::none:
	default:
		throw std::runtime_error("Invalid or unsupported game mode!");
	}

	std::string data;
	if (!utils::io::read_file(binary, &data))
	{
		throw std::runtime_error(utils::string::va(
			"Failed to read game binary (%s)!\nPlease copy mwx.exe into your Call of Duty: Modern Warfare Remastered installation folder and run it from there.",
			binary.data()));
	}

	get_aslr_patched_binary(&binary, &data);
 
#ifdef INJECT_HOST_AS_LIB
	return loader.load_library(binary, base_address);
#else
	*base_address = 0x140000000;
	return loader.load(self, data);
#endif
}

void remove_crash_file()
{
	utils::io::remove_file("__h1Exe");
}

void enable_dpi_awareness()
{
	const utils::nt::library user32{"user32.dll"};
	
	{
		const auto set_dpi = user32
			? user32.get_proc<BOOL(WINAPI*)(DPI_AWARENESS_CONTEXT)>(
				"SetProcessDpiAwarenessContext")
			: nullptr;
		if (set_dpi)
		{
			set_dpi(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
			return;
		}
	}

	{
		const utils::nt::library shcore{"shcore.dll"};
		const auto set_dpi = shcore
			? shcore.get_proc<HRESULT(WINAPI*)(PROCESS_DPI_AWARENESS)>(
				"SetProcessDpiAwareness")
			: nullptr;
		if (set_dpi)
		{
			set_dpi(PROCESS_PER_MONITOR_DPI_AWARE);
			return;
		}
	}

	{
		const auto set_dpi = user32
			? user32.get_proc<BOOL(WINAPI*)()>(
				"SetProcessDPIAware")
			: nullptr;
		if (set_dpi)
		{
			set_dpi();
		}
	}
}

void limit_parallel_dll_loading()
{
	const utils::nt::library self;
	const auto registry_path = R"(Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\)" + self.
		get_name();

	HKEY key = nullptr;
	if (RegCreateKeyA(HKEY_LOCAL_MACHINE, registry_path.data(), &key) == ERROR_SUCCESS)
	{
		RegCloseKey(key);
	}

	key = nullptr;
	if (RegOpenKeyExA(
		HKEY_LOCAL_MACHINE, registry_path.data(), 0,
		KEY_ALL_ACCESS, &key) != ERROR_SUCCESS)
	{
		return;
	}

	DWORD value = 1;
	RegSetValueExA(key, "MaxLoaderThreads", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value), sizeof(value));

	RegCloseKey(key);
}

// MWX: the tool modes (-mcp, -repack) finish all their work and then die in the CRT static
// teardown (0xC0000409) of the game components, so leave without running static destructors.
[[noreturn]] static void fast_exit(const int code)
{
	fflush(stdout);
	fflush(stderr);
	TerminateProcess(GetCurrentProcess(), static_cast<UINT>(code));
	for (;;) Sleep(1000);
}

int main()
{
	// MWX: `mwx.exe -mcp` runs only the MCP bridge (stdio), no game
	if (utils::flags::has_flag("mcp"))
	{
		fast_exit(mcp::run());
	}

	// MWX: `mwx.exe -repack <all|zones>` / `-repack-restore <all|zones>`, no game
	if (utils::flags::has_flag("repack") || utils::flags::has_flag("repack-restore"))
	{
		ShowWindow(GetConsoleWindow(), SW_SHOW); // the console component hides it at startup
		const auto restore = utils::flags::has_flag("repack-restore");
		const auto what = utils::flags::get_flag(restore ? "repack-restore" : "repack");
		fast_exit(repack::run(what.value_or("all"), restore));
	}

	ShowWindow(GetConsoleWindow(), SW_HIDE);

	// STAB abort: run pre_destroy (joins every component thread) before any static destructor.
	// Registered after static init, so atexit runs it first; a still-joinable global std::thread
	// destroyed at exit calls std::terminate -> abort (WER c0000409 code 7).
	std::atexit([] { component_loader::pre_destroy(); });

	load_timing::begin(utils::flags::has_flag("dedicated"));
	load_timing::acquire_startup_lock();
	load_timing::mark("main() entered");

	FARPROC entry_point;

	// leaving these for Windows only for now, need to test to see if we can have for Wine -mikey
	if (!utils::nt::is_wine())
	{
		enable_dpi_awareness();
	
		// This requires admin privilege, but I suppose many
		// people will start with admin rights if it crashes.
		limit_parallel_dll_loading();
	}

	srand(uint32_t(time(nullptr)));
	remove_crash_file();

	{
		auto premature_shutdown = true;
		const auto _ = gsl::finally([&premature_shutdown]()
		{
			if (premature_shutdown)
			{
				component_loader::pre_destroy();
			}
		});

		try
		{
			if (!component_loader::post_start()) return 0;

			auto mode = detect_mode_from_arguments();

			game::environment::set_mode(mode);

			load_timing::mark("components started (post_start)");
			entry_point = load_binary(mode, &game::base_address);
			load_timing::mark("game binary loaded");
			if (!entry_point)
			{
				throw std::runtime_error("Unable to load binary into memory");
			}

			if (!component_loader::post_load()) return 0;
			load_timing::mark("post_load done");

			premature_shutdown = false;
		}
		catch (std::exception& e)
		{
			MSG_BOX_ERROR(e.what());
			return 1;
		}
	}

	return static_cast<int>(entry_point());
}

int __stdcall WinMain(HINSTANCE, HINSTANCE, PSTR, int)
{
	return main();
}
