#pragma once

// Per-era classes (v14 item 2, integrator). The engine keeps the classes in the profile's mpdata
// blob (players2\<profile>\h2mdta, "mpdata"; h2mcdta is "commondata", patches.cpp:798-799 renames
// the engine's own names). The blob is binary and engine-owned, so this component does not parse it:
// it swaps the FILES at a switch, atomically, and leaves era hmw's file exactly as the engine wrote
// it.
//
//   switch hmw -> mwr   save the live h2mdta/h2mcdta as era_hmw.h2mdta/.h2mcdta,
//                       load era_mwr.* over the live file when it exists (else the player starts the
//                       era with the classes they have; the class code turns a gun the era does not
//                       have into the era's preset, ERA-SPLIT E1)
//   switch mwr -> hmw   save the live files as era_mwr.*, load era_hmw.* back
//
// Every write is a tmp file plus a rename, so a crash cannot leave half a profile. The engine reads
// the profile when it builds the frontend; MAIN's switch reloads the frontend (era::set ->
// ui_scripting::restart), so the loaded classes are the new era's.
namespace era_classes
{
	// The folder the live profile lives in ("players2/user" on this install): the one directory under
	// players2 that holds h2mdta. Empty when none exists.
	std::string profile_dir();

	// Where an era's classes are kept. Era hmw has no file: its classes are the live ones.
	std::string era_file(const std::string& era, const char* file);

	// Swap the live profile to the era (called on every era change). Never throws; logs.
	void apply(const std::string& previous, const std::string& next);

	// Console check (mwx_era_classes): what is live, what files exist per era.
	void status();
}
