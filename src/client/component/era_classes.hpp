#pragma once

// Per-era classes (v15 point 1 + v16 point 1, integrator). The classes live in the engine's profile
// blob (players2\<profile>\h2mdta, "mpdata"; h2mcdta is "commondata"). The blob is binary and
// engine-owned, so this component does not parse or copy it.
//
// Hard rule (user, 24 Dec 18:00): **the live files h2mdta / h2mcdta always belong to era hmw and are
// never written by another era.**
//
// v16 point 1 (24 Dec 18:40): the WRITE path must follow what is in MEMORY, not era::current(). A
// switch does not re-read the profile, so right after "mwr -> hmw" the memory still holds mwr's
// classes; a save then wrote them into the live hmw file. So:
//   * READS  ask for the CURRENT era's file (that is how an era's classes get in),
//   * WRITES go to the file of `loaded_era` - the era whose blob was read last with success,
//   * `loaded_era` changes only on a successful read of the mpdata blob.
// Every read and write is logged (file, era, size) into mwx-logs\era-classes.txt and the console.
namespace era_classes
{
	enum class access
	{
		read,
		write
	};

	// What the storage service is doing right now (set by the bdStorage handlers).
	// `data` is the file about to be written (its crc says which era it belongs to).
	void set_access(access mode, const std::string* data = nullptr);
	access current_access();

	// The era whose mpdata blob was read last with success ("hmw" until the first read).
	std::string loaded_era();
	void set_loaded_era(const std::string& era);

	// true while the engine has the player's stats in memory (not in the main menu after a start)
	bool memory_loaded();

	// The mpdata file the engine uses for this call: current era for reads, loaded era for writes.
	std::string mpdata_path();

	// The folder the live (era hmw) profile lives in, e.g. "players2/user". Empty when none exists.
	std::string profile_dir();

	// The mpdata file of one era (era hmw: the live one).
	std::string era_profile(const std::string& era);

	// Called on every era change: logs which profile the era uses and whether it exists yet.
	void apply(const std::string& previous, const std::string& next);

	// Console check (mwx_era_classes): what is live, what files exist per era, which era is loaded.
	void status();

	// A log line for the file (file, era, size, read/write) - the proof for MAIN's test.
	void log_access(const char* what, const std::string& path, const std::string& era, size_t size);

	// v20 point 3: the commondata blob (h2mcdta) is never split by us, but it shrank in MAIN's session
	// (228 -> 112 B). Keep the last good copy (h2mcdta.bak1..3) and log every size change, so nothing
	// is lost and the next shrink can be read from the two files.
	void backup_common_data(const std::string& path, size_t new_size);
}
