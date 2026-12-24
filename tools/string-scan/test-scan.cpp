// Offline test of the script-string bucket scan (src\client\component\gsc\sl_string_scan.hpp).
//
//   cl @test.rsp && test-scan.exe            the unit tests
//   test-scan.exe --vectors                  string, len, hash, bucket - check-engine-code.py
//                                            compares them with the engine's own instructions
//
// The table is built by hand: a chain that has the id, one that has not, a chain that ends at link 0
// (the engine's endless case), a garbage link, and the len >= 0x100 hash. The text of a string
// starts 8 bytes after the pointer SL_FreeString gets, so the tests write a header first.
#include "sl_string_scan.hpp"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace
{
	int failures = 0;

	void check(const bool ok, const char* what)
	{
		std::printf("%s %s\n", ok ? "PASS" : "FAIL", what);
		if (!ok)
		{
			++failures;
		}
	}

	// a string as SL_FreeString gets it: 8 bytes of header, then the text (see test_chain)
	std::vector<unsigned int> make_table()
	{
		return std::vector<unsigned int>(sl_scan::table_size * 2, 0);
	}

	// an entry of a chain: id at +4, link to the next entry (0 = end)
	void set_entry(std::vector<unsigned int>& table, const unsigned int index, const unsigned int id,
		const unsigned int next)
	{
		table[index * 2] = next & sl_scan::link_mask;
		table[index * 2 + 1] = id;
	}

	void test_hash()
	{
		// h = c + 31*h over the TEXT (pointer + 8), signed chars
		const char* text = "abc";
		unsigned int expected = 0;
		for (int i = 0; i < 3; ++i)
		{
			expected = 31u * expected + static_cast<unsigned int>(static_cast<int>(static_cast<signed char>(text[i])));
		}

		check(sl_scan::hash_text(text, 3) == expected, "hash_text follows h = 31*h + c");
		check(sl_scan::hash_text("abcd", 4) == sl_scan::hash_text("abcdef", 4), "hash_text stops at len");
		check(sl_scan::hash_text("a\0b", 3) == 'a', "hash_text stops at a NUL");
		check(sl_scan::hash_text("\x80", 1) == 0xFFFFFF80u, "a byte >= 0x80 hashes as a negative char");
		check(sl_scan::hash_text("ignored", 0) == sl_scan::hash_text("ignored", 7),
			"len 0 means no limit (the engine skips the count check)");
		check(sl_scan::hash("ignored", 0x100) == 0x40, "len >= 0x100 hashes as len >> 2");
		check(sl_scan::hash("ignored", 0x201) == 0x80, "a longer string hashes as len >> 2");

		// hash() hashes from the pointer's +8: the header bytes must not count
		unsigned int block[3] = {0xDEADBEEF, 0xFEEDFACE, 0};
		char* block_ptr = reinterpret_cast<char*>(block);
		std::memcpy(block_ptr + 8, "abc", 3);
		check(sl_scan::hash(block_ptr, 3) == expected, "hash starts at the pointer + 8");
	}

	void test_chain()
	{
		auto table = make_table();

		// a text block: 8 bytes of header + the text
		struct
		{
			unsigned int header[2];
			char text[16];
		} block{};

		std::strcpy(block.text, "clients");
		const auto* ptr = reinterpret_cast<const char*>(&block);
		const auto bucket = sl_scan::bucket_of(ptr, 7);

		// bucket slot -> 7 -> 9 -> link 0; the id 0x5598 is on entry 9
		set_entry(table, bucket, 0x1111, 7);
		set_entry(table, 7, 0x2222, 9);
		set_entry(table, 9, 0x5598, 0);

		unsigned int steps = 0;
		check(sl_scan::in_chain(table.data(), 0x5598, ptr, 7, &steps), "the id on the third entry is found");
		check(steps == 2, "it takes two hops");
		check(!sl_scan::in_chain(table.data(), 0x9999, ptr, 7), "another id is not found");

		// the chain ends at link 0: the engine would continue at entry 0 (the free list)
		set_entry(table, 9, 0x5598, 0);
		check(!sl_scan::in_chain(table.data(), 0x4242, ptr, 7), "the end of the chain is 'not found'");
	}

	void test_ring()
	{
		auto table = make_table();

		struct
		{
			unsigned int header[2];
			char text[8];
		} block{};

		std::strcpy(block.text, "ring");
		const auto* ptr = reinterpret_cast<const char*>(&block);
		const auto bucket = sl_scan::bucket_of(ptr, 4);

		// a ring that never reaches the bucket slot: bucket -> 3 -> 5 -> 3
		set_entry(table, bucket, 0x1000, 3);
		set_entry(table, 3, 0x1001, 5);
		set_entry(table, 5, 0x1002, 3);

		unsigned int steps = 0;
		check(!sl_scan::in_chain(table.data(), 0x5598, ptr, 4, &steps), "a ring without the id ends");
		check(steps >= sl_scan::max_steps - 1, "the ring ends at the step limit");
	}

	void test_garbage_link()
	{
		auto table = make_table();

		struct
		{
			unsigned int header[2];
			char text[12];
		} block{};

		std::strcpy(block.text, "garbage");
		const auto* ptr = reinterpret_cast<const char*>(&block);
		const auto bucket = sl_scan::bucket_of(ptr, 7);

		table[bucket * 2] = 0x3FFFF; // outside the table
		check(!sl_scan::in_chain(table.data(), 0x5598, ptr, 7), "a link outside the table ends the walk");
	}

	void print_vectors()
	{
		const char* texts[] = {"", "a", "abc", "clients", "mwx_era", "ui_mp_timer_countdown",
			"h2_mp5k_mp_a#none_f#base", "\x80\x7f", "with space"};

		std::printf("# text\tlen\thash\tbucket\n");

		for (const auto* text : texts)
		{
			const auto len = static_cast<unsigned int>(std::strlen(text));
			struct
			{
				unsigned int header[2];
				char text[128];
			} block{};

			std::strncpy(block.text, text, sizeof(block.text) - 1);
			const auto* ptr = reinterpret_cast<const char*>(&block);

			std::printf("%s\t%u\t%u\t%u\n", text, len, sl_scan::hash(ptr, len),
				sl_scan::bucket_of(ptr, len));
		}
	}
}

int main(int argc, char** argv)
{
	if (argc > 1 && std::strcmp(argv[1], "--vectors") == 0)
	{
		print_vectors();
		return 0;
	}

	test_hash();
	test_chain();
	test_ring();
	test_garbage_link();

	std::printf("%d failure(s)\n", failures);
	return failures == 0 ? 0 : 1;
}
