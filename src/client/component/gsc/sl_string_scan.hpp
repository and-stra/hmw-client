#pragma once

// The engine's script-string hash table, read-only (24 Dec 2026, MODES).
//
// Used by script_string_guard.cpp: before SL_FreeString (game+0x508120) unlinks a string it walks
// the string's hash bucket looking for the id - and when the id is not in the chain the walk has no
// end condition and the game hangs at match end (Terminal freeze, reports\CRASH-MATCH-END.md). This
// scan answers "is the id in its bucket" with an end condition, so the guard can skip the unlink.
//
// Table layout (same as script_strings.cpp, from SL_GetStringOfSize):
//   game+0xB08FF80, 65536 entries, 8 bytes each: entry[i] = { unsigned int link; unsigned int id; }
//   link's low 18 bits point at the next entry of the chain (0 = end); entry 0 is the free list head.
//   Bucket of a string: hash % 0xFFFF + 1.
//   Hash: h = c + 31*h over the string's chars; a string of 0x100 chars or more hashes as len >> 2.
//
// Kept header-only and free of engine types so tools\string-scan can compile and test it offline.
namespace sl_scan
{
	constexpr unsigned int table_size = 0x10000; // entries
	constexpr unsigned int link_mask = 0x3FFFF;  // low 18 bits of the link
	constexpr unsigned int bucket_count = 0xFFFF;
	constexpr unsigned int long_string = 0x100;

	inline unsigned int hash(const char* str, const unsigned int len)
	{
		if (len >= long_string)
		{
			return len >> 2;
		}

		unsigned int h = 0;

		for (unsigned int i = 0; i < len && str; ++i)
		{
			h = static_cast<unsigned char>(str[i]) + 31u * h;
		}

		return h;
	}

	// The bucket head of a string (an entry index; 0 = empty).
	inline unsigned int bucket_of(const char* str, const unsigned int len)
	{
		return hash(str, len) % bucket_count + 1;
	}

	// Walks the bucket chain of `id` and reports whether it is there. Ends at 65536 steps (a ring that
	// never comes back to the head) and on a link outside the table. `steps` is for diagnostics.
	inline bool in_chain(const unsigned int* table, const unsigned int id, const char* str,
		const unsigned int len, unsigned int* steps = nullptr)
	{
		unsigned int entry = table[bucket_of(str, len) * 2];
		unsigned int walked = 0;

		while (entry != 0 && walked < table_size)
		{
			if (entry >= table_size)
			{
				break; // garbage link: treat as "not found" instead of following it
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
			++walked;
		}

		if (steps)
		{
			*steps = walked;
		}

		return false;
	}

	// The same scan with the length the engine may have used (len - 1 when the intern hash left the
	// NUL out): true when either bucket has the id.
	inline bool in_chain_any(const unsigned int* table, const unsigned int id, const char* str,
		const unsigned int len, unsigned int* steps = nullptr)
	{
		if (in_chain(table, id, str, len, steps))
		{
			return true;
		}

		if (len > 0 && in_chain(table, id, str, len - 1, steps))
		{
			return true;
		}

		return false;
	}
}
