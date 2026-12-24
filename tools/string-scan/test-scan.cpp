// Offline test of the script-string bucket scan (src\client\component\gsc\sl_string_scan.hpp).
//
// Builds small tables itself: a chain that has the id, one that has not, a ring that never comes
// back to the head, a garbage link, and a long string (>= 0x100 chars, hash = len >> 2).
//
// The real table (game+0xB08FF80): entry 0 is the free-list head; a bucket head holds only a LINK to
// the first entry of its chain (never an id itself), and each entry is { link, id }.
//
//   cl @test.rsp   (see test.rsp: /I the header, MSVC includes + libs)   -> test-scan.exe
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

	// the bucket head: a link to the first entry of the chain
	void set_head(std::vector<unsigned int>& table, const unsigned int bucket, const unsigned int first)
	{
		table[bucket * 2] = first & sl_scan::link_mask;
	}

	void test_hash()
	{
		unsigned int expected = 0;
		const char* text = "abc";
		for (int i = 0; i < 3; ++i)
		{
			expected = static_cast<unsigned char>(text[i]) + 31 * expected;
		}

		check(sl_scan::hash(text, 3) == expected, "hash follows c + 31*h");
		check(sl_scan::hash("abcd", 4) == sl_scan::hash("abcdef", 4), "hash stops at len");
		check(sl_scan::hash("ignored", 0x100) == 0x40, "a string of 0x100 chars hashes as len >> 2");
		check(sl_scan::hash("ignored", 0x201) == 0x80, "a longer string hashes as len >> 2");
	}

	void test_found()
	{
		auto table = make_table();
		const char* text = "clients";
		const auto bucket = sl_scan::bucket_of(text, 8);

		// head -> 7 -> 9 -> end, the id 0x5598 is on entry 9
		set_head(table, bucket, 7);
		set_entry(table, 7, 0x2222, 9);
		set_entry(table, 9, 0x5598, 0);

		unsigned int steps = 0;
		check(sl_scan::in_chain(table.data(), 0x5598, text, 8, &steps), "the id on the second entry is found");
		check(steps == 1, "it takes one hop after the head");
		check(!sl_scan::in_chain(table.data(), 0x9999, text, 8), "another id is not found");
	}

	void test_missing()
	{
		auto table = make_table();
		const char* text = "gone";
		const auto bucket = sl_scan::bucket_of(text, 5);

		set_head(table, bucket, 3);
		set_entry(table, 3, 0x1001, 0);

		check(!sl_scan::in_chain(table.data(), 0x5598, text, 5), "a freed id is not in its bucket");
	}

	void test_ring()
	{
		auto table = make_table();
		const char* text = "ring";
		const auto bucket = sl_scan::bucket_of(text, 5);

		// a ring that never comes back to the head: head -> 3 -> 5 -> 3
		set_head(table, bucket, 3);
		set_entry(table, 3, 0x1001, 5);
		set_entry(table, 5, 0x1002, 3);

		unsigned int steps = 0;
		check(!sl_scan::in_chain(table.data(), 0x5598, text, 5, &steps), "a ring without the id ends");
		check(steps >= sl_scan::table_size - 1, "the ring ends at the step limit");
	}

	void test_garbage_link()
	{
		auto table = make_table();
		const char* text = "garbage";
		const auto bucket = sl_scan::bucket_of(text, 8);

		table[bucket * 2] = 0x3FFFF; // outside the table
		check(!sl_scan::in_chain(table.data(), 0x5598, text, 8), "a link outside the table ends the walk");
	}

	void test_len_variant()
	{
		auto table = make_table();
		const char* text = "sixsix";

		// the engine may have hashed with or without the NUL: the id sits in the len-1 bucket
		set_head(table, sl_scan::bucket_of(text, 6), 11);
		set_entry(table, 11, 0x5598, 0);

		check(!sl_scan::in_chain(table.data(), 0x5598, text, 7), "the longer length alone misses it");
		check(sl_scan::in_chain_any(table.data(), 0x5598, text, 7), "in_chain_any finds it with len - 1");
	}
}

int main()
{
	test_hash();
	test_found();
	test_missing();
	test_ring();
	test_garbage_link();
	test_len_variant();

	std::printf("%d failure(s)\n", failures);
	return failures == 0 ? 0 : 1;
}
