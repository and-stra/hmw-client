#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "game/game.hpp"

#include "component/console.hpp"
#include "component/game_module.hpp"
#include "component/load_timing.hpp"
#include "component/scheduler.hpp"

#include <utils/hook.hpp>
#include <utils/concurrency.hpp>
#include <utils/flags.hpp>
#include <utils/string.hpp>

#include <atomic>
#include <chrono>

#include "integrity.hpp"
#include "breakpoints.hpp"
#include "window_variations.hpp"


#include "utils/obfus.hpp"

// STAB-18 (3 Dec 2026): the int 2D traps are patched in release too, as upstream h1-mod does.
// Unpatched, every trap raises a real EXCEPTION_BREAKPOINT that Arxan's vectored handler answers
// by rewriting the thread context; in about 1 of 15 cold starts its SHA-1 check then ran with a
// broken frame (null buffer at [rbp+0x30], output 0x6000000000 at [rbp+0x38]): STAB-16 and STAB-17
// fired and the start still died at rip 0 a moment later (load_times.log: every STAB-16 line is
// followed by a STAB-0 execute fault at 0x0). HMW disabled the patch for "instability"; its copy
// kept the handler map without a lock and zeroed the context after a handled trap - upstream
// guards the map and keeps the context. -no-int2d-patch restores the old behaviour (A/B tests).
#define PATCH_BREAKPOINTS

#define PRECOMPUTED_INTEGRITY_CHECKS
#define PRECOMPUTED_BREAKPOINTS

#define ProcessDebugPort 7
#define ProcessDebugObjectHandle 30
#define ProcessDebugFlags 31

namespace arxan
{
	namespace integrity
	{
		const std::vector<std::pair<uint8_t*, size_t>>& get_text_sections()
		{
			static const std::vector<std::pair<uint8_t*, size_t>> text = []
			{
				std::vector<std::pair<uint8_t*, size_t>> texts{};

				const utils::nt::library game{ game_module::get_game_module() };
				for (const auto& section : game.get_section_headers())
				{
					if (section->Characteristics & IMAGE_SCN_MEM_EXECUTE)
					{
						texts.emplace_back(game.get_ptr() + section->VirtualAddress, section->Misc.VirtualSize);
					}
				}

				return texts;
			}();

			return text;
		}

		bool is_in_texts(const uint64_t addr)
		{
			const auto& texts = get_text_sections();
			for (const auto& text : texts)
			{
				const auto start = reinterpret_cast<ULONG_PTR>(text.first);
				if (addr >= start && addr <= (start + text.second))
				{
					return true;
				}
			}

			return false;
		}

		bool is_in_texts(const void* addr)
		{
			return is_in_texts(reinterpret_cast<uint64_t>(addr));
		}

		struct integrity_handler_context
		{
			uint32_t* computed_checksum;
			uint32_t* original_checksum;
		};

		bool is_on_stack(uint8_t* stack_frame, const void* pointer)
		{
			const auto stack_value = reinterpret_cast<uint64_t>(stack_frame);
			const auto pointer_value = reinterpret_cast<uint64_t>(pointer);

			const auto diff = static_cast<int64_t>(stack_value - pointer_value);
			return std::abs(diff) < 0x1000;
		}

		// Pretty trashy, but working, heuristic to search the integrity handler context
		bool is_handler_context(uint8_t* stack_frame, const uint32_t computed_checksum, const uint32_t frame_offset)
		{
			const auto* potential_context = reinterpret_cast<integrity_handler_context*>(stack_frame + frame_offset);
			return is_on_stack(stack_frame, potential_context->computed_checksum)
				&& *potential_context->computed_checksum == computed_checksum
				&& is_in_texts(potential_context->original_checksum);
		}

		integrity_handler_context* search_handler_context(uint8_t* stack_frame, const uint32_t computed_checksum)
		{
			for (uint32_t frame_offset = 0; frame_offset < 0x90; frame_offset += 8)
			{
				if (is_handler_context(stack_frame, computed_checksum, frame_offset))
				{
					return reinterpret_cast<integrity_handler_context*>(stack_frame + frame_offset);
				}
			}

			return nullptr;
		}

		// CLEAN-STATE C1 (14 Dec 2026): the 0xC0000096 trap at game+0x31FF13 is Arxan running a
		// wrongly decrypted function (a tampered range in its key). A failed context search below
		// used to be silent (OutputDebugString only), so record every check site: lock-free here
		// (this runs inside Arxan's check, on any thread), written to load_times.log by flush_sites.
		constexpr size_t max_sites = 1024;
		constexpr uint32_t site_equal = 1, site_adjusted = 2, site_not_found = 4;
		std::atomic<uint64_t> site_address[max_sites]{};
		std::atomic<uint32_t> site_state[max_sites]{};
		std::atomic<uint32_t> site_logged[max_sites]{};
		std::atomic<uint32_t> site_values[max_sites][2]{};
		std::atomic<uint64_t> site_calls{0};

		void record_site(const uint64_t address, const uint32_t state, const uint32_t current, const uint32_t correct)
		{
			++site_calls;
			for (size_t probe = 0; probe < max_sites; ++probe)
			{
				const auto index = (address * 0x9E3779B97F4A7C15ull >> 54) + probe & (max_sites - 1);
				auto expected = 0ull;
				if (site_address[index].compare_exchange_strong(expected, address) || expected == address)
				{
					if (!(site_state[index].fetch_or(state) & state) && state != site_equal)
					{
						site_values[index][0] = current;
						site_values[index][1] = correct;
					}
					return;
				}
			}
		}

		// CLEAN-STATE C1 (14 Dec): the 0x14031FF13 trap is Arxan's in-place decryption (0x31FE60) on the
		// Stream thread, in the one-time init 0x12BC40 after a zone load - it runs in every start but traps
		// in a few. Record every code write (utils::hook observer, installed at static init on the main
		// thread) and log the late ones (after 3 s or from another thread) with the integrity sites.
		constexpr size_t max_patches = 8192;
		struct patch_entry
		{
			std::atomic<uint64_t> place;
			std::atomic<uint64_t> ms;
			std::atomic<const char*> kind;
			std::atomic<uint32_t> length;
			std::atomic<uint32_t> thread;
			std::atomic<uint32_t> ready;
		};
		patch_entry patches[max_patches]{};
		std::atomic<uint64_t> patch_count{0};
		std::atomic<uint64_t> patch_flushed{0};
		std::atomic<uint64_t> patch_dropped{0};
		const auto patch_clock_start = std::chrono::steady_clock::now();
		DWORD patch_main_thread = 0;

		void record_patch(void* place, const size_t length, const char* kind)
		{
			const auto index = patch_count.fetch_add(1);
			if (index >= max_patches)
			{
				patch_dropped.fetch_add(1);
				return;
			}

			auto& entry = patches[index];
			entry.place.store(reinterpret_cast<uint64_t>(place));
			entry.length.store(static_cast<uint32_t>(length));
			entry.thread.store(GetCurrentThreadId());
			entry.kind.store(kind);
			entry.ms.store(static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
				std::chrono::steady_clock::now() - patch_clock_start).count()));
			entry.ready.store(1, std::memory_order_release);
		}

		[[maybe_unused]] const auto patch_observer_installed = []()
		{
			patch_main_thread = GetCurrentThreadId();
			utils::hook::set_patch_observer(record_patch);
			return true;
		}();

		void flush_patches()
		{
			const auto count = std::min<uint64_t>(patch_count.load(), max_patches);
			auto index = patch_flushed.load();
			for (; index < count; ++index)
			{
				auto& entry = patches[index];
				if (!entry.ready.load(std::memory_order_acquire))
				{
					break;
				}

				const auto ms = entry.ms.load();
				const auto thread = entry.thread.load();
				if (ms < 3000 && thread == patch_main_thread)
				{
					continue;
				}

				const auto place = entry.place.load();
				const auto in_game = game::base_address && place >= game::base_address &&
					place < game::base_address + 0x20000000;
				load_timing::log_line(utils::string::va(
					"[patch] #%llu +%llu ms thread %u%s %s 0x%llX (game+0x%llX) len %u",
					static_cast<unsigned long long>(index), static_cast<unsigned long long>(ms), thread,
					thread == patch_main_thread ? " (main)" : "", entry.kind.load(),
					static_cast<unsigned long long>(place),
					static_cast<unsigned long long>(in_game ? place - game::base_address : 0), entry.length.load()));
			}
			patch_flushed.store(index);

			if (const auto dropped = patch_dropped.exchange(0))
			{
				load_timing::log_line(utils::string::va("[patch] %llu write(s) past the %zu-entry log",
					static_cast<unsigned long long>(dropped), max_patches));
			}
		}

		void flush_sites()
		{
			flush_patches();
			for (size_t index = 0; index < max_sites; ++index)
			{
				const auto address = site_address[index].load();
				if (!address)
				{
					continue;
				}

				const auto state = site_state[index].load();
				const auto fresh = state & ~site_logged[index].fetch_or(state);
				if (!fresh)
				{
					continue;
				}

				const auto in_game = game::base_address && address >= game::base_address;
				load_timing::log_line(utils::string::va(
					"[arxan] integrity check at 0x%llX (game+0x%llX): %s%s%s computed %08X original %08X (calls so far %llu)",
					static_cast<unsigned long long>(address),
					static_cast<unsigned long long>(in_game ? address - game::base_address : 0),
					fresh & site_equal ? "intact " : "", fresh & site_adjusted ? "ADJUSTED " : "",
					fresh & site_not_found ? "CONTEXT-NOT-FOUND " : "", site_values[index][0].load(),
					site_values[index][1].load(), static_cast<unsigned long long>(site_calls.load())));
			}
		}

		uint32_t adjust_integrity_checksum(const uint64_t return_address, uint8_t* stack_frame,
			const uint32_t current_checksum)
		{
			[[maybe_unused]] const auto handler_address = return_address - 5;
			const auto* context = search_handler_context(stack_frame, current_checksum);

			if (!context)
			{
				record_site(return_address, site_not_found, current_checksum, 0);
				OutputDebugStringA(utils::string::va(OBF("Unable to find frame offset for: %llX"), return_address));
				return current_checksum;
			}

			const auto correct_checksum = *context->original_checksum;
			*context->computed_checksum = correct_checksum;
			record_site(return_address, current_checksum == correct_checksum ? site_equal : site_adjusted,
				current_checksum, correct_checksum);

			if (current_checksum != correct_checksum)
			{
#ifdef DEBUG
				OutputDebugStringA(utils::string::va(OBF("Adjusting checksum (%llX): %X -> %X"), handler_address,
					current_checksum, correct_checksum));
#endif
			}

			return correct_checksum;
		}

		void patch_intact_basic_block_integrity_check(void* address)
		{
			const auto game_address = reinterpret_cast<uint64_t>(address);
			constexpr auto inst_len = 3;

			const auto next_inst_addr = game_address + inst_len;
			const auto next_inst = *reinterpret_cast<uint32_t*>(next_inst_addr);

			if ((next_inst & 0xFF00FFFF) != 0xFF004583)
			{
				throw std::runtime_error(utils::string::va(OBF("Unable to patch intact basic block: %llX"), game_address));
			}

			const auto other_frame_offset = static_cast<uint8_t>(next_inst >> 16);
			static const auto stub = utils::hook::assemble([](utils::hook::assembler& a)
			{
				a.push(rax);

				a.mov(rax, qword_ptr(rsp, 8));
				a.sub(rax, 2); // Skip the push we inserted

				a.push(rax);
				a.pushad64();

				a.mov(r8, qword_ptr(rsp, 0x88));
				a.mov(rcx, rax);
				a.mov(rdx, rbp);
				a.call_aligned(adjust_integrity_checksum);

				a.mov(qword_ptr(rsp, 0x80), rax);

				a.popad64();
				a.pop(rax);

				a.add(rsp, 8);

				a.mov(dword_ptr(rdx, rcx, 4), eax);

				a.pop(rax); // return addr
				a.xchg(rax, qword_ptr(rsp)); // switch with push

				a.add(dword_ptr(rbp, rax), 0xFFFFFFFF);

				a.mov(rax, dword_ptr(rdx, rcx, 4)); // restore rax

				a.ret();
			});

			// push other_frame_offset
			utils::hook::set<uint16_t>(game_address, static_cast<uint16_t>(0x6A | (other_frame_offset << 8)));
			utils::hook::call(game_address + 2, stub);
		}

		void patch_split_basic_block_integrity_check(void* address)
		{
			const auto game_address = reinterpret_cast<uint64_t>(address);
			constexpr auto inst_len = 3;

			const auto next_inst_addr = game_address + inst_len;

			if (*reinterpret_cast<uint8_t*>(next_inst_addr) != 0xE9)
			{
				throw std::runtime_error(utils::string::va("Unable to patch split basic block: %llX", game_address));
			}

			const auto jump_target = utils::hook::extract<void*>(reinterpret_cast<void*>(next_inst_addr + 1));
			const auto stub = utils::hook::assemble([jump_target](utils::hook::assembler& a)
			{
				a.push(rax);

				a.mov(rax, qword_ptr(rsp, 8));
				a.push(rax);

				a.pushad64();

				a.mov(r8, qword_ptr(rsp, 0x88));
				a.mov(rcx, rax);
				a.mov(rdx, rbp);
				a.call_aligned(adjust_integrity_checksum);

				a.mov(qword_ptr(rsp, 0x80), rax);

				a.popad64();
				a.pop(rax);

				a.add(rsp, 8);

				a.mov(dword_ptr(rdx, rcx, 4), eax);

				a.add(rsp, 8);

				a.jmp(jump_target);
			});

			utils::hook::call(game_address, stub);
		}

#ifdef PRECOMPUTED_INTEGRITY_CHECKS
		void search_and_patch_integrity_checks_precomputed()
		{
			for (const auto i : intact_integrity_check_blocks)
			{
				patch_intact_basic_block_integrity_check(reinterpret_cast<void*>(i));
			}
			for (const auto i : split_integrity_check_blocks)
			{
				patch_split_basic_block_integrity_check(reinterpret_cast<void*>(i));
			}
		}
#endif

		void search_and_patch_integrity_checks()
		{
#ifdef PRECOMPUTED_INTEGRITY_CHECKS
			assert(game::base_address == 0x140000000);
			search_and_patch_integrity_checks_precomputed();
#else
			const auto intact_results = "89 04 8A 83 45 ? FF"_sig;
			const auto split_results = "89 04 8A E9"_sig;

			for (auto* i : intact_results)
			{
				patch_intact_basic_block_integrity_check(i);
			}

			for (auto* i : split_results)
			{
				patch_split_basic_block_integrity_check(i);
			}
#endif
		}
	}
	using namespace integrity;

	void flush_integrity_sites()
	{
		integrity::flush_sites();
	}

	// C1 (0xC0000096 at 0x14031FF13) and C5 (0x1401C7CB5), 18 Dec 2026: eight game functions are stored encrypted as one
	// group. Each has a source table it decrypts the group from. The repair guard 0x151692BAB fills all eight tables from a
	// master copy, but only with their raw form (master XOR 0xC2EC5BBE), not the form the functions need. If one of them
	// runs after that, it decrypts garbage. Healthy starts never write these tables after the unpack, so the repair is
	// blocked. docs/subsystems/arxan.md has the proof.
	namespace table_guard
	{
		struct source_table
		{
			uint64_t address;
			uint64_t hash; // FNV-1a over its dwords in the valid state
		};

		constexpr uint64_t table_size = 0x1EC00;
		constexpr source_table tables[] =
		{
			{0x1515C0814, 0x0A611F2DC2A6D976},
			{0x151697B32, 0x3BE92A2ADE2C152F},
			{0x1516E584C, 0x29C23A6012EBFEEF},
			{0x151714EB5, 0x9E4C2DE31C56B22F},
			{0x151843F19, 0x8B6DA2ADDA6A271E},
			{0x15186B2A5, 0xAC5D844D471D6EE6},
			{0x1518C61B1, 0x35AD643DE07CB56E},
			{0x151A8A0FD, 0x8E9C6655911DD013},
		};

		std::atomic<bool> active{false};
		std::atomic<uint32_t> blocked{0};

		uint64_t hash_table(const uint64_t address)
		{
			auto hash = 0xCBF29CE484222325ull;
			const auto* words = reinterpret_cast<const uint32_t*>(address);
			for (size_t i = 0; i < table_size / sizeof(uint32_t); ++i)
			{
				hash = (hash ^ words[i]) * 0x100000001B3ull;
			}
			return hash;
		}

		bool is_valid()
		{
			return std::ranges::all_of(tables, [](const source_table& table)
			{
				return hash_table(table.address) == table.hash;
			});
		}

		void start()
		{
			if (utils::flags::has_flag("no-table-guard"))
			{
				return;
			}

			active = is_valid();
			load_timing::log_line(active
				? "[arxan] table_guard: source tables valid, protected"
				: "[arxan] table_guard: source tables are not in the valid state, NOT protected");
		}

		// true: the write would damage a table and must be skipped
		bool block(const uint64_t address, const uint64_t* stack)
		{
			if (!active)
			{
				return false;
			}

			const auto in_table = std::ranges::any_of(tables, [address](const source_table& table)
			{
				return address >= table.address && address < table.address + table_size;
			});

			if (!in_table)
			{
				return false;
			}

			if (blocked.fetch_add(1) == 0)
			{
				std::string line = utils::string::va("[arxan] table_guard: repair write to 0x%llX BLOCKED (thread %lu), callers:",
					static_cast<unsigned long long>(address), GetCurrentThreadId());
				const auto* end = reinterpret_cast<const uint64_t*>(reinterpret_cast<const NT_TIB*>(NtCurrentTeb())->StackBase);
				auto count = 0;
				for (const auto* entry = stack; entry < end && count < 40; ++entry)
				{
					if (*entry > game::base_address + 0x1000 && *entry < game::base_address + 0x8C0000)
					{
						line.append(utils::string::va(" %llX", static_cast<unsigned long long>(*entry)));
						++count;
					}
				}
				load_timing::log_line(line);
			}

			return true;
		}
	}

	// ARXAN-HEAL A (16 Dec 2026): port S2x's al/eax self-heal interception. H1 has only the al
	// ("88 02 83 45 20 FF" = mov [rdx],al; add [rbp+20h],-1) and eax ("89 02 8B 45 20" = mov [rdx],eax;
	// mov eax,[rbp+20h]) heal-stub variants - S2x's eax_split / eax_obfuscated are WWII-only and absent
	// here (ARXAN-RESEARCH-15DEC.md: 66 al + 83 eax in the menu dump, 0 of the other two). Each stub is an
	// Arxan repair guard that restores original bytes over a region; left alone it can revert OUR patches
	// mid-run (the shape of the S2x-CR ~1/10-launch 0xC0000409 fix). We hook each and skip the write when
	// its destination overlaps a region WE patched, reusing integrity::record_patch's observed-write list
	// (every utils::hook write in the client) as the protected set - built lazily on the first heal, by
	// which point all our integrity/int2d/anti-debug patches are applied and recorded.
	namespace code_healing
	{
		struct patch_range
		{
			uint64_t start;
			uint64_t end;
		};

		std::vector<patch_range> build_protected_ranges()
		{
			std::vector<patch_range> ranges;
			const auto count = std::min<uint64_t>(integrity::patch_count.load(), integrity::max_patches);
			ranges.reserve(static_cast<size_t>(count));
			for (uint64_t i = 0; i < count; ++i)
			{
				auto& entry = integrity::patches[i];
				if (!entry.ready.load(std::memory_order_acquire))
				{
					continue;
				}

				const auto place = entry.place.load();
				const auto length = entry.length.load();
				if (!place || !length)
				{
					continue;
				}

				ranges.push_back({place, place + length});
			}

			std::sort(ranges.begin(), ranges.end(), [](const patch_range& a, const patch_range& b)
			{
				return a.start < b.start;
			});

			// Merge overlapping/adjacent ranges so a single upper_bound answers an overlap query.
			size_t merged = 0;
			for (const auto range : ranges)
			{
				if (merged != 0 && range.start <= ranges[merged - 1].end)
				{
					ranges[merged - 1].end = std::max(ranges[merged - 1].end, range.end);
				}
				else
				{
					ranges[merged++] = range;
				}
			}
			ranges.resize(merged);
			return ranges;
		}

		const std::vector<patch_range>& get_protected_ranges()
		{
			// Built once on the first heal. new'd and never freed: game hooks can run during static
			// destruction, so a destroyed vector here would be a use-after-free (same reason as S2x).
			static const auto* ranges = new std::vector<patch_range>(build_protected_ranges());
			return *ranges;
		}

		// Win64 ABI: rcx = heal destination, edx = write length, r8 = stack (for the log). Called from the asm stubs below.
		bool allow_code_healing(void* heal_location, const uint32_t patch_length, const uint64_t* stack)
		{
			const auto heal_start = reinterpret_cast<uint64_t>(heal_location);
			if (table_guard::block(heal_start, stack))
			{
				return false;
			}

			const auto heal_end = heal_start + patch_length;

			const auto& ranges = get_protected_ranges();
			const auto range = std::upper_bound(ranges.begin(), ranges.end(), heal_start,
				[](const uint64_t address, const patch_range& candidate)
			{
				return address < candidate.end;
			});

			if (range != ranges.end() && range->start < heal_end)
			{
				return false; // the heal would overwrite one of our patches: skip it
			}

			return true;
		}

		void patch_healing_al(void* address)
		{
			static const auto stub = utils::hook::assemble([](utils::hook::assembler& a)
			{
				a.pushad64();

				const auto skip_update = a.newLabel();

				a.mov(rcx, rdx); // rdx = heal destination
				a.mov(edx, 1);   // al = 1 byte
				a.mov(r8, rsp);
				a.call_aligned(allow_code_healing);

				a.test(al, al);
				a.jz(skip_update);

				a.popad64();
				// original: mov [rdx], al ; add dword [rbp+20h], -1
				a.mov(byte_ptr(rdx), al);
				a.add(dword_ptr(rbp, 0x20), -1);
				a.ret();

				a.bind(skip_update);
				a.popad64();
				// blocked: drop the write, keep the loop counter decrement
				a.add(dword_ptr(rbp, 0x20), -1);
				a.ret();
			});

			// the call overwrites 5 bytes; nop the 6th (the sig is 6) and mimic both insns in the stub
			utils::hook::nop(reinterpret_cast<uint64_t>(address), 6);
			utils::hook::call(reinterpret_cast<uint64_t>(address), stub);
		}

		void patch_healing_eax(void* address)
		{
			static const auto stub = utils::hook::assemble([](utils::hook::assembler& a)
			{
				a.pushad64();

				const auto skip_update = a.newLabel();

				a.mov(rcx, rdx); // rdx = heal destination
				a.mov(edx, 4);   // eax = 4 bytes
				a.mov(r8, rsp);
				a.call_aligned(allow_code_healing);

				a.test(al, al);
				a.jz(skip_update);

				a.popad64();
				// original: mov [rdx], eax ; mov eax, [rbp+20h]
				a.mov(dword_ptr(rdx), eax);
				a.mov(eax, dword_ptr(rbp, 0x20));
				a.ret();

				a.bind(skip_update);
				a.popad64();
				// blocked: skip the write but still reload eax as the original did
				a.mov(eax, dword_ptr(rbp, 0x20));
				a.ret();
			});

			// the call overwrites exactly the 5-byte "89 02 8B 45 20" store+reload; the stub mimics both
			utils::hook::call(reinterpret_cast<uint64_t>(address), stub);
		}

		void patch_code_healing()
		{
			const auto mod = game_module::get_game_module();

			size_t al_count = 0;
			for (auto* i : utils::hook::signature("88 02 83 45 20 FF", mod).process())
			{
				patch_healing_al(i);
				++al_count;
			}

			size_t eax_count = 0;
			for (auto* i : utils::hook::signature("89 02 8B 45 20", mod).process())
			{
				patch_healing_eax(i);
				++eax_count;
			}

			// VERIFY on the first build: the menu dump holds 66 al + 83 eax. A live count far below that
			// means the Arxan-appended section was still encrypted at post_unpack and the scan must move
			// later (scheduler) until Arxan decrypts it. Safe either way: a sig only matches decrypted
			// stub bytes, so we never patch garbage - an undercount is missed hardening, not a crash.
			load_timing::log_line(utils::string::va(
				"[arxan] code_healing: intercepted %zu al + %zu eax self-heal stub(s)", al_count, eax_count));
		}
	}

	namespace anti_debug
	{
		utils::hook::detour nt_close_hook;
		utils::hook::detour nt_query_information_process_hook;

		NTSTATUS WINAPI nt_query_information_process_stub(const HANDLE handle, const PROCESSINFOCLASS info_class,
			const PVOID info,
			const ULONG info_length, const PULONG ret_length)
		{
			auto* orig = static_cast<decltype(NtQueryInformationProcess)*>(nt_query_information_process_hook.get_original());
			auto status = orig(handle, info_class, info, info_length, ret_length);

			if (NT_SUCCESS(status))
			{
				if (info_class == ProcessDebugObjectHandle)
				{
					*static_cast<HANDLE*>(info) = nullptr;
					return static_cast<LONG>(0xC0000353);
				}
				else if (info_class == ProcessDebugPort)
				{
					*static_cast<HANDLE*>(info) = nullptr;
				}
				else if (info_class == ProcessDebugFlags)
				{
					*static_cast<ULONG*>(info) = 1;
				}
			}

			return status;
		}

		NTSTATUS NTAPI nt_close_stub(const HANDLE handle)
		{
			char info[16]{};
			if (NtQueryObject(handle, OBJECT_INFORMATION_CLASS(4), &info, 2, nullptr) >= 0 && size_t(handle) != 0x12345)
			{
				auto* orig = static_cast<decltype(NtClose)*>(nt_close_hook.get_original());
				return orig(handle);
			}

			return STATUS_INVALID_HANDLE;
		}

		void hide_being_debugged()
		{
			auto* const peb = PPEB(__readgsqword(0x60));
			peb->BeingDebugged = false;
			*reinterpret_cast<PDWORD>(LPSTR(peb) + 0xBC) &= ~0x70; // NtGlobalFlag
		}

		void remove_hardware_breakpoints()
		{
			CONTEXT context;
			ZeroMemory(&context, sizeof(context));
			context.ContextFlags = CONTEXT_DEBUG_REGISTERS;

			auto* const thread = GetCurrentThread();
			GetThreadContext(thread, &context);

			context.Dr0 = 0;
			context.Dr1 = 0;
			context.Dr2 = 0;
			context.Dr3 = 0;
			context.Dr6 = 0;
			context.Dr7 = 0;

			SetThreadContext(thread, &context);
		}

		LONG WINAPI exception_filter(const LPEXCEPTION_POINTERS info)
		{
			if (info->ExceptionRecord->ExceptionCode == STATUS_INVALID_HANDLE)
			{
				return EXCEPTION_CONTINUE_EXECUTION;
			}

			return EXCEPTION_CONTINUE_SEARCH;
		}

		BOOL WINAPI set_thread_context_stub(const HANDLE thread, CONTEXT* context)
		{
			if (context->ContextFlags == CONTEXT_DEBUG_REGISTERS)
			{
				return TRUE;
			}

			return SetThreadContext(thread, context);
		}

		enum dbg_funcs_e
		{
			DbgBreakPoint,
			DbgUserBreakPoint,
			DbgUiConnectToDbg,
			DbgUiContinue,
			DbgUiConvertStateChangeStructure,
			DbgUiDebugActiveProcess,
			DbgUiGetThreadDebugObject,
			DbgUiIssueRemoteBreakin,
			DbgUiRemoteBreakin,
			DbgUiSetThreadDebugObject,
			DbgUiStopDebugging,
			DbgUiWaitStateChange,
			DbgPrintReturnControlC,
			DbgPrompt,
			DBG_FUNCS_COUNT,
		};
		const char* dbg_funcs_names[] =
		{
			"DbgBreakPoint",
			"DbgUserBreakPoint",
			"DbgUiConnectToDbg",
			"DbgUiContinue",
			"DbgUiConvertStateChangeStructure",
			"DbgUiDebugActiveProcess",
			"DbgUiGetThreadDebugObject",
			"DbgUiIssueRemoteBreakin",
			"DbgUiRemoteBreakin",
			"DbgUiSetThreadDebugObject",
			"DbgUiStopDebugging",
			"DbgUiWaitStateChange",
			"DbgPrintReturnControlC",
			"DbgPrompt",
		};
		struct dbg_func_bytes_s
		{
			std::uint8_t buffer[15];
		};
		dbg_func_bytes_s dbg_func_bytes[DBG_FUNCS_COUNT];
		void* dbg_func_procs[DBG_FUNCS_COUNT]{};

		void store_debug_functions()
		{
			const utils::nt::library ntdll(OBF("ntdll.dll"));

			for (auto i = 0; i < DBG_FUNCS_COUNT; i++)
			{
				dbg_func_procs[i] = ntdll.get_proc<void*>(dbg_funcs_names[i]);
				memcpy(dbg_func_bytes[i].buffer, dbg_func_procs[i], sizeof(dbg_func_bytes[i].buffer));
			}
		}

		void restore_debug_functions()
		{
			for (auto i = 0; i < DBG_FUNCS_COUNT; i++)
			{
				utils::hook::copy(dbg_func_procs[i], dbg_func_bytes[i].buffer, sizeof(dbg_func_bytes[i].buffer));
			}
		}

#ifdef PATCH_BREAKPOINTS
		namespace breakpoints
		{
			utils::concurrency::container<std::unordered_map<PVOID, void*>> handle_handler;

			void fake_breakpoint_trigger(void* address, _CONTEXT* fake_context)
			{
				_EXCEPTION_POINTERS fake_info{};
				_EXCEPTION_RECORD fake_record{};
				fake_info.ExceptionRecord = &fake_record;
				fake_info.ContextRecord = fake_context;

				fake_record.ExceptionAddress = reinterpret_cast<void*>(reinterpret_cast<std::uint64_t>(address) + 3);
				fake_record.ExceptionCode = EXCEPTION_BREAKPOINT;

				// get_raw: the trap fires inside a handler call too, so no lock here (as upstream)
				for (const auto& handler : handle_handler.get_raw())
				{
					if (handler.second)
					{
						const auto result = utils::hook::invoke<LONG>(handler.second, &fake_info);
						if (result)
						{
							break;
						}
					}
				}
			}

			void patch_int2d_trap(void* address)
			{
				const auto game_address = reinterpret_cast<std::uint64_t>(address);

				const auto jump_target = utils::hook::extract<void*>(reinterpret_cast<void*>(game_address + 3));

				_CONTEXT* fake_context = new _CONTEXT{};
				const auto stub = utils::hook::assemble([address, jump_target, fake_context](utils::hook::assembler& a)
				{
					a.push(rcx);
					a.mov(rcx, fake_context);
					a.call_aligned(RtlCaptureContext);
					a.pop(rcx);

					a.pushad64();
					a.mov(rcx, address);
					a.mov(rdx, fake_context);
					a.call_aligned(fake_breakpoint_trigger);
					a.popad64();

					a.jmp(jump_target);
				});

				utils::hook::nop(game_address, 7);
				utils::hook::jump(game_address, stub, false);
			}

#ifdef PRECOMPUTED_BREAKPOINTS
			void patch_breakpoints_precomputed()
			{
				for (const auto i : int2d_breakpoint_addresses)
				{
					patch_int2d_trap(reinterpret_cast<void*>(i));
				}
			}
#endif

			void patch_breakpoints()
			{
				static bool once = false;
				if (once)
				{
					return;
				}
				once = true;

#ifdef PRECOMPUTED_BREAKPOINTS
				assert(game::base_address == 0x140000000);
				patch_breakpoints_precomputed();
#else
				const auto int2d_results = utils::hook::signature("CD 2D E9 ? ? ? ?", game_module::get_game_module()).process();
				for (auto* i : int2d_results)
				{
					patch_int2d_trap(i);
				}
#endif
			}

			PVOID WINAPI add_vectored_exception_handler_stub(ULONG first, PVECTORED_EXCEPTION_HANDLER handler)
			{
				breakpoints::patch_breakpoints();

				auto handle = AddVectoredExceptionHandler(first, handler);
				handle_handler.access([&](std::unordered_map<PVOID, void*>& p)
				{
					p[handle] = handler;
				});

				return handle;
			}

			ULONG WINAPI remove_vectored_exception_handler_stub(PVOID handle)
			{
				handle_handler.access([&](std::unordered_map<PVOID, void*>& p)
				{
					p[handle] = nullptr;
				});
				return RemoveVectoredExceptionHandler(handle);
			}
		}
#endif



		static BOOL enumWindowCallback(HWND hWnd, LPARAM lparam) {
			int length = GetWindowTextLength(hWnd);
			char* buffer = new char[length + 1];
			GetWindowText(hWnd, buffer, length + 1);
			std::string windowTitle(buffer);
			delete[] buffer;

			// List visible windows with a non-empty title
			if (IsWindowVisible(hWnd) && length != 0) {
				int variationsSize = sizeof(window_variations) / sizeof(window_variations[0]);

				// Loop over the variations array
				for (int i = 0; i < variationsSize; ++i) {
					auto clean_variation = utils::string::to_lower(window_variations[i]);

					// Search for complete matches
					std::string lowerWindowTitle = utils::string::to_lower(windowTitle);
					size_t pos = lowerWindowTitle.find(clean_variation);

					// Check whether the variation is available as a complete word
					while (pos != std::string::npos) {
						bool isStart = (pos == 0 || lowerWindowTitle[pos - 1] == ' '); 
						bool isEnd = (pos + clean_variation.length() == lowerWindowTitle.length() || lowerWindowTitle[pos + clean_variation.length()] == ' ');

						if (isStart && isEnd) {
							exit(0); 
							break;
						}

						pos = lowerWindowTitle.find(clean_variation, pos + 1);
					}
				}
			}
			return TRUE;
		}

		static const char* dodgy_modules[] = {
			"unlockall.dll",
			"Unlockall.dll",
			"UNLOCKALL.DLL",
			"UnlockAll.dll",
			"unlockAll.dll",
			"uNLOCKaLL.dll",
			"UNLOCKaLL.DLL",
			"unlock4ll.dll",
			"unlock@ll.dll",
			"unlock411.dll",
			"un10ck4ll.dll",
			"un10ck@ll.dll",
			"unlock_all.dll",
			"unlock-all.dll",
			"unlockall .dll",
			"unlockall(1).dll",
			"unlockall_123.dll",
			"unl0ck4ll.dll",
			"unlockall!dll",
			"unlockall_dll",
			"unl0ck4ll",
			"ByteMeEngine"
		};

		void CheckLoadedModules()
		{
			HMODULE hMods[1024];
			HANDLE hProcess = GetCurrentProcess();
			DWORD cbNeeded;

			if (EnumProcessModules(hProcess, hMods, sizeof(hMods), &cbNeeded)) {
				for (int i = 0; i < (cbNeeded / sizeof(HMODULE)); i++) {
					TCHAR szModName[MAX_PATH];
					if (GetModuleFileNameEx(hProcess, hMods[i], szModName, sizeof(szModName) / sizeof(TCHAR))) {
						for (auto i = 0; i < ARRAYSIZE(dodgy_modules); i++)
						{
							if (strstr(utils::string::to_lower(szModName).c_str(), dodgy_modules[i]))
							{
								exit(0);
								break;
							}
						}
					}
				}
			}
		}
	}
	using namespace anti_debug;

	class component final : public component_interface
	{
	public:
		void* load_import(const std::string& library, const std::string& function) override
		{
			if (function == "SetThreadContext")
			{
				return set_thread_context_stub;
			}

#ifdef PATCH_BREAKPOINTS
			if (!utils::nt::is_wine() && !utils::flags::has_flag("no-int2d-patch"))
			{
				if (function == "AddVectoredExceptionHandler")
				{
					return breakpoints::add_vectored_exception_handler_stub;
				}
				else if (function == "RemoveVectoredExceptionHandler")
				{
					return breakpoints::remove_vectored_exception_handler_stub;
				}
			}
#endif

			return nullptr;
		}

		void post_start() override
		{
			// MWX: no HMW anti-cheat scan. It enumerated all windows and modules in a 0 ms loop
			// (CPU waste), quit silently via exit(0) on blocked window titles/DLL names, and crashed
			// in ntdll when a DLL unloaded between EnumProcessModules and GetModuleFileNameEx
			// (minidumps 2026-11-20 17:10 and 2026-11-22 01:20).
		}

		void post_load() override
		{
#ifdef DEBUG
#ifndef PATCH_BREAKPOINTS
			printf("PATCH_BREAKPOINTS is disabled\n");
#endif
#endif

			// 7 Dec: patch_int2d_trap needs trampolines within +-2 GB of the game module. Nothing
			// reserved one before Arxan's AddVectoredExceptionHandler call (the client itself is in
			// range, no trampolines), and by then the game's allocations can fill the window: 3
			// crashes on 6/7 Dec ("Failed to allocate" in get_memory_near, mwx.exe.8612/5904.dmp),
			// more often as the zones grew (STAB-16). Reserve the blocks now, while the window is free.
			// get_memory_near takes the LOWEST free block in [address - 2 GB, address + 2 GB], so a block
			// reserved for the module base sits ~2 GB below it, out of range for the higher traps:
			// reserve for the highest trap first (that block covers the whole trap range), then for
			// every trap (each call reuses a block in range; a new one only if none is).
#ifdef PRECOMPUTED_BREAKPOINTS
			if (game::base_address == 0x140000000)
			{
				auto highest = int2d_breakpoint_addresses[0];
				for (const auto address : int2d_breakpoint_addresses)
				{
					highest = std::max(highest, address);
				}

				auto reserved = utils::hook::reserve_near(reinterpret_cast<void*>(highest));
				for (const auto address : int2d_breakpoint_addresses)
				{
					reserved = utils::hook::reserve_near(reinterpret_cast<void*>(address)) && reserved;
				}

				if (!reserved)
				{
					// v25: this runs in post_load, before the console component's printf detour exists -
					// the debugger gets the line (a console:: call here is the 10b / 10c start crash)
					OutputDebugStringA("arxan: no trampoline memory near the game module\n");
				}
			}
#endif

			remove_hardware_breakpoints();
			hide_being_debugged();
			scheduler::loop(hide_being_debugged, scheduler::pipeline::async);
			scheduler::loop(flush_sites, scheduler::pipeline::async, 1000ms);
			store_debug_functions();

			const utils::nt::library ntdll(OBF("ntdll.dll"));
			nt_close_hook.create(ntdll.get_proc<void*>("NtClose"), nt_close_stub);

			const auto nt_query_information_process = ntdll.get_proc<void*>("NtQueryInformationProcess");
			nt_query_information_process_hook.create(nt_query_information_process, nt_query_information_process_stub);
			nt_query_information_process_hook.move();

			AddVectoredExceptionHandler(1, exception_filter);
		}

		void post_unpack() override
		{
			remove_hardware_breakpoints();
			search_and_patch_integrity_checks();

			// ARXAN-HEAL A: stop Arxan's al/eax repair guards from reverting our patches (opt-out with
			// -no-code-healing while A/B testing the cold-start death rate).
			if (!utils::flags::has_flag("no-code-healing"))
			{
				table_guard::start();
				code_healing::patch_code_healing();
			}

			restore_debug_functions();
		}
	};
}

REGISTER_COMPONENT(arxan::component)
