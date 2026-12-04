#include "minidump.hpp"

#include <DbgHelp.h>
#pragma comment(lib, "dbghelp.lib")

#include <algorithm>
#include <cstdint>

#include <gsl/gsl>

namespace exception
{
	namespace
	{
		constexpr MINIDUMP_TYPE get_minidump_type()
		{
			const auto type = MiniDumpIgnoreInaccessibleMemory //
				| MiniDumpWithHandleData //
				| MiniDumpScanMemory //
				| MiniDumpWithProcessThreadData //
				| MiniDumpWithFullMemoryInfo //
				| MiniDumpWithThreadInfo //
				| MiniDumpWithUnloadedModules;

			return static_cast<MINIDUMP_TYPE>(type);
		}

		std::string get_temp_filename()
		{
			char filename[MAX_PATH] = {0};
			char pathname[MAX_PATH] = {0};

			GetTempPathA(sizeof(pathname), pathname);
			GetTempFileNameA(pathname, "HMW-", 0, filename);
			return filename;
		}

		HANDLE write_dump_to_temp_file(const LPEXCEPTION_POINTERS exceptioninfo)
		{
			MINIDUMP_EXCEPTION_INFORMATION minidump_exception_info = {GetCurrentThreadId(), exceptioninfo, FALSE};

			auto* const file_handle = CreateFileA(get_temp_filename().data(), GENERIC_WRITE | GENERIC_READ,
			                                      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
			                                      FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE,
			                                      nullptr);

			if (!MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), file_handle, get_minidump_type(),
			                       &minidump_exception_info,
			                       nullptr,
			                       nullptr))
			{
				MessageBoxA(nullptr, "There was an error creating the minidump! Hit OK to close the program.",
				            "Minidump Error", MB_OK | MB_ICONERROR);
				TerminateProcess(GetCurrentProcess(), 123);
			}

			return file_handle;
		}

		std::string read_file(HANDLE file_handle)
		{
			FlushFileBuffers(file_handle);
			SetFilePointer(file_handle, 0, nullptr, FILE_BEGIN);

			std::string buffer{};

			DWORD bytes_read = 0;
			char temp_bytes[0x2000];

			do
			{
				if (!ReadFile(file_handle, temp_bytes, sizeof(temp_bytes), &bytes_read, nullptr))
				{
					return {};
				}

				buffer.append(temp_bytes, bytes_read);
			}
			while (bytes_read == sizeof(temp_bytes));

			return buffer;
		}
	}

	bool create_hang_dump_file(const char* path, const bool full_memory)
	{
		// DUMP-1: a hung process has no exception record, so the thread stacks and the memory
		// they reference are what makes the dump readable (the DB lock owner, the zone tables).
		// The default is deliberately *not* the whole address space: that was 11.6 GB per stall
		// and filled F: during QUEUE-10. `mwx_hang_dump 2` opts into it for a deep look.
		auto type = static_cast<unsigned>(MiniDumpWithDataSegs
			| MiniDumpWithThreadInfo
			| MiniDumpWithIndirectlyReferencedMemory
			| MiniDumpWithHandleData
			| MiniDumpIgnoreInaccessibleMemory
			| MiniDumpWithUnloadedModules);

		if (full_memory)
		{
			type |= MiniDumpWithFullMemory;
		}

		const auto file_handle = CreateFileA(path, GENERIC_WRITE | GENERIC_READ,
			FILE_SHARE_READ, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);

		if (file_handle == INVALID_HANDLE_VALUE)
		{
			return false;
		}

		const auto _ = gsl::finally([file_handle]()
		{
			CloseHandle(file_handle);
		});

		return MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), file_handle,
			static_cast<MINIDUMP_TYPE>(type), nullptr, nullptr, nullptr) != FALSE;
	}

	std::string create_minidump(const LPEXCEPTION_POINTERS exceptioninfo)
	{
		auto* const file_handle = write_dump_to_temp_file(exceptioninfo);

		const auto _ = gsl::finally([file_handle]()
		{
			CloseHandle(file_handle);
		});

		return read_file(file_handle);
	}

	namespace
	{
		// QUEUE-19 12d arm D: keep the game module's image and 64 KB around every register value in
		// the dump, nothing else beyond what the dump type already asks for.
		struct stab16_dump_range
		{
			std::uintptr_t image_begin = 0;
			std::uintptr_t image_end = 0;
			std::uintptr_t registers[24] = {};
			int register_count = 0;
		};

		BOOL CALLBACK stab16_memory_callback(PVOID param, PMINIDUMP_CALLBACK_INPUT input,
		                                     PMINIDUMP_CALLBACK_OUTPUT output)
		{
			if (input == nullptr || output == nullptr)
			{
				return TRUE;
			}

			if (input->CallbackType != MemoryCallback)
			{
				return TRUE;
			}

			const auto* range = static_cast<const stab16_dump_range*>(param);
			// This SDK's MINIDUMP_CALLBACK_INPUT has no `Memory` member; the callback union starts
			// at the SecondaryFlags offset, so read the memory descriptor from there.
			const auto* descriptor = reinterpret_cast<const MINIDUMP_MEMORY_DESCRIPTOR*>(&input->SecondaryFlags);
			if (range == nullptr || descriptor->StartOfMemoryRange == 0 || descriptor->Memory.DataSize == 0)
			{
				output->MemoryBase = 0;
				output->MemorySize = 0;
				return TRUE;
			}

			constexpr std::uintptr_t window = 0x10000;
			const auto begin = static_cast<std::uintptr_t>(descriptor->StartOfMemoryRange);
			const auto range_end = begin + descriptor->Memory.DataSize;

			bool include = false;
			std::uintptr_t keep_begin = begin;
			std::uintptr_t keep_end = range_end;

			if (range->image_begin != 0 && begin < range->image_end && range_end > range->image_begin)
			{
				include = true;
				keep_begin = range->image_begin < keep_begin ? range->image_begin : keep_begin;
				keep_end = range->image_end > keep_end ? range->image_end : keep_end;
			}

			for (auto i = 0; i < range->register_count; ++i)
			{
				const auto value = range->registers[i];
				if (value == 0)
				{
					continue;
				}
				if (value >= begin && value < range_end)
				{
					include = true;
					continue;
				}
				if (value + window >= begin && value <= range_end + window)
				{
					include = true;
					keep_begin = value > window && value - window < keep_begin ? value - window : keep_begin;
					keep_end = value + window > keep_end ? value + window : keep_end;
				}
			}

			output->MemoryBase = include ? static_cast<ULONG64>(keep_begin) : 0;
			output->MemorySize = include ? static_cast<ULONG>(keep_end - keep_begin) : 0;
			return TRUE;
		}
	}

	bool create_stab16_dump(const char* path, const LPEXCEPTION_POINTERS exceptioninfo, const std::uintptr_t image_begin, const std::uintptr_t image_end)
	{
		auto type = static_cast<unsigned>(MiniDumpWithDataSegs | MiniDumpWithIndirectlyReferencedMemory |
		                                  MiniDumpWithThreadInfo | MiniDumpWithHandleData |
		                                  MiniDumpWithFullMemoryInfo | MiniDumpWithUnloadedModules |
		                                  MiniDumpIgnoreInaccessibleMemory);

		const auto file_handle = CreateFileA(path, GENERIC_WRITE | GENERIC_READ, FILE_SHARE_READ, nullptr,
		                                     CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
		if (file_handle == INVALID_HANDLE_VALUE)
		{
			return false;
		}

		const auto _ = gsl::finally([file_handle]()
		{
			CloseHandle(file_handle);
		});

		stab16_dump_range range{};
		if (exceptioninfo != nullptr && exceptioninfo->ContextRecord != nullptr)
		{
			const auto* context = exceptioninfo->ContextRecord;
			std::uintptr_t registers[] = {context->Rax, context->Rbx, context->Rcx, context->Rdx,
			                              context->Rsi, context->Rdi, context->Rbp, context->Rsp,
			                              context->R8,  context->R9,  context->R10, context->R11,
			                              context->R12, context->R13, context->R14, context->R15,
			                              context->Rip};
			range.register_count = static_cast<int>(std::size(registers));
			std::copy(std::begin(registers), std::end(registers), range.registers);
		}
		range.image_begin = image_begin;
		range.image_end = image_end;

		MINIDUMP_EXCEPTION_INFORMATION exception_information = {GetCurrentThreadId(), exceptioninfo, FALSE};
		MINIDUMP_CALLBACK_INFORMATION callback_information = {};
		callback_information.CallbackRoutine = stab16_memory_callback;
		callback_information.CallbackParam = &range;

		return MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), file_handle,
		                         static_cast<MINIDUMP_TYPE>(type),
		                         exceptioninfo != nullptr ? &exception_information : nullptr, nullptr,
		                         &callback_information) != FALSE;
	}
}
