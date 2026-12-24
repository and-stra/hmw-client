#pragma once

// Per-era classes (v15 point 1, integrator). The classes live in the engine's profile blob
// (players2\<profile>\h2mdta, "mpdata"; h2mcdta is "commondata"). The blob is binary and
// engine-owned, so this component does not parse or copy it.
//
// Hard rule (user, 24 Dec 18:00): **the live files h2mdta / h2mcdta always belong to era hmw and are
// never written by another era.** So nothing here copies a file over another: the engine itself is
// pointed at a per-era file for the mpdata blob (demonware/bdStorage::get_user_file_path ->
// players2/user/era_<era>/h2mdta), and the commondata blob stays common (settings, keys, rank).
// A new era starts with an EMPTY folder - the engine writes a fresh profile there, i.e. the era's
// presets, never a copy of hmw's classes.
//
// What this component does: report (console command mwx_era_classes, mwx-logs\era-classes.txt) and
// log every switch, so MAIN can see which file the era uses. No file is written here.
namespace era_classes
{
	// The folder the live (era hmw) profile lives in, e.g. "players2/user". Empty when none exists.
	std::string profile_dir();

	// The mpdata file the engine uses for an era (era hmw: the live one).
	std::string era_profile(const std::string& era);

	// Called on every era change: logs which profile the new era uses and whether it exists yet.
	void apply(const std::string& previous, const std::string& next);

	// Console check (mwx_era_classes): what is live, what files exist per era.
	void status();
}
