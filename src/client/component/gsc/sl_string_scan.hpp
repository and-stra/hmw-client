#pragma once

// The engine's script-string hash table, read-only (24 Dec 2026, MODES v9).
//
// Used by script_string_guard.cpp: SL_FreeString (game+0x508120) walks the string's bucket looking
// for the id, and the walk has no end condition - an id that is not in its bucket falls into the
// free list (link 0 -> entry 0 -> entry 0 ...) and the game hangs (Terminal freeze,
// reports\CRASH-MATCH-END.md). This scan answers "is the id in its bucket" the way the engine does.
//
// Everything here is taken from the real instructions (runtime dump
// F:\refs\binaries\runtime-dumps\h1_mp64_ship-menu-dump.bin, decoded by tools\string-scan\
// check-engine-code.py):
//
//   game+0x508138  mov ebp, ecx              id
//   game+0x50813a  lea r9, [rdx + 8]         the TEXT starts 8 bytes after the pointer SL_FreeString
//                                            gets (rdx points at the string's 8-byte header)
//   game+0x50815a  movsx eax, byte [r9]      the hash adds the SIGNED char (bytes >= 0x80 subtract)
//   game+0x508160  imul ecx, ecx, 0x1f       h = h * 31
//   game+0x508166  add ecx, eax              h += c
//   game+0x508152  test ebx, ebx / cmp edx, ebx / jge
//                                            at most len chars, and a NUL always ends it
//   game+0x508173  cmp ebx, 0x100 / shr ecx, 2
//                                            len >= 0x100 -> h = len >> 2
//   game+0x508180  mul ecx (0x80008001) / shr edx, 0xf / imul eax, edx, 0xffff / sub ecx, eax
//                                            bucket = h % 0xFFFF
//   game+0x508194  lea edi, [rcx + 1]        bucket += 1 (entry 0 is the free-list head)
//   game+0x5081bb  mov r8d, [rsi] / and r8d, 0x3ffff / lea rax, [r8*8] / lea rcx, [rax + r15]
//   game+0x5081d1  cmp dword [rsi + 4], ebp  the bucket slot itself holds the first entry's id
//   game+0x508201  mov edi, r8d / mov r8d, [rax + r15] / and 0x3ffff / cmp [rax + r15 + 4], ebp
//   game+0x50821c  jne 0x508201              the walk: no test for link == 0 (that is the bug)
//
// Table layout: game+0xB08FF80, 65536 entries of 8 bytes, entry = { u32 link | flags; u32 id };
// the link's low 18 bits are the next entry index, 0 ends a chain (and entry 0 is the free list).
//
// Header-only and free of engine types so tools\string-scan can compile and test it offline.

namespace sl_scan
{
	constexpr unsigned int table_size = 0x10000;  // entries
	constexpr unsigned int link_mask = 0x3FFFF;   // low 18 bits of the link word
	constexpr unsigned int bucket_count = 0xFFFF; // h % 0xFFFF + 1
	constexpr unsigned int long_string = 0x100;   // len >= 0x100 hashes as len >> 2
	constexpr unsigned int header = 8;            // the text starts 8 bytes into the string
	constexpr unsigned int max_steps = 70000;     // the guard's end condition (the engine has none)

	// h = h * 31 + (signed char) text[i], over at most len chars and never past a NUL
	inline unsigned int hash_text(const char* text, const unsigned int len)
	{
		unsigned int h = 0;

		if (!text)
		{
			return 0;
		}

		for (unsigned int i = 0; ; ++i)
		{
			const signed char c = static_cast<signed char>(text[i]);

			if (c == 0)
			{
				break;
			}

			if (len != 0 && i >= len)
			{
				break;
			}

			h = 31u * h + static_cast<unsigned int>(static_cast<int>(c));
		}

		return h;
	}

	// The hash the engine uses for a string pointer it was given (the pointer of SL_FreeString, whose
	// text starts at +8).
	inline unsigned int hash(const char* str, const unsigned int len)
	{
		if (len >= long_string)
		{
			return len >> 2;
		}

		return hash_text(str ? str + header : nullptr, len);
	}

	// The bucket slot of a string (an entry index, 1..0xFFFF).
	inline unsigned int bucket_of(const char* str, const unsigned int len)
	{
		return hash(str, len) % bucket_count + 1;
	}

	// Walks the bucket chain of `id` from the bucket slot the engine would start at. Ends on a link 0
	// (the engine's missing end condition: it would fall into the free list), on a link outside the
	// table, and after max_steps. `steps` is for the diagnostics line.
	inline bool in_chain(const unsigned int* table, const unsigned int id, const char* str,
		const unsigned int len, unsigned int* steps = nullptr)
	{
		unsigned int entry = bucket_of(str, len);
		unsigned int walked = 0;

		while (walked < max_steps)
		{
			if (entry >= table_size)
			{
				break; // garbage link: not found instead of following it
			}

			if (table[entry * 2 + 1] == id)
			{
				if (steps)
				{
					*steps = walked;
				}

				return true;
			}

			entry = table[entry * 2] & link_mask;

			if (entry == 0)
			{
				break; // the chain ends: the engine would continue at entry 0 (the free list)
			}

			++walked;
		}

		if (steps)
		{
			*steps = walked;
		}

		return false;
	}

	// The engine's text of a string pointer (for the log line).
	inline const char* text_of(const char* str)
	{
		return str ? str + header : nullptr;
	}
}
