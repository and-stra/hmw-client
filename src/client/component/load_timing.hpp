#pragma once

namespace load_timing
{
	// Called when the game starts reading a fastfile (DB_InitLoadXFile).
	void zone_start(const char* name);

	// Called when the load that started with zone_start(name) has returned (the
	// DB_TryLoadXFileInternal wrapper). Closes the zone and, when the outermost load is done,
	// disarms the hang watchdog - a transient zone (mp_vm_*) has no "next zone" finish mark.
	void zone_end(const char* name);

	// True while a fastfile load is in progress (the hang watchdog's arm state).
	bool is_loading();

	// Starts a new block in the log (called at the start of main)
	void begin(bool dedicated);

	// Serializes the engine's early init with other MWX processes in this session. A second
	// process started while another one is still initializing exits silently (no output, no
	// crash dump), so the init phase is guarded by a named mutex. Released automatically on
	// the first main-thread frame (or after a watchdog timeout / process exit).
	void acquire_startup_lock();
	void release_startup_lock();

	// Writes one line (with the time since start) to the console and to mwx-logs\load_times.log.
	void mark(const std::string& event);

	// QUEUE-19 12f (N20): the first main-thread frame was reached - a crash before it is inside
	// the Arxan startup window and may self-restart.
	bool first_frame_done();

	// STALL-1B: a plain line in load_times.log + the console (no zone state change). Used by
	// the fatal-error paths so the reason is in the log even when no dialog is shown.
	void log_line(const std::string& line);

	// STALL-1B: write the hang-style text + one dump right now (the watchdog's file layout,
	// same folder and caps) and return. Used by a fatal error in test mode, which then exits
	// instead of blocking on a MessageBox.
	void write_diagnostic_dump(const std::string& reason);

	// ZONE-4: remembers the last asset lookups that missed the database (the one a stalled
	// main thread waits for is the last entry). Printed by the hang dump; no I/O per call.
	void note_lookup(int type, const char* name);

	// N9-2: per-image and per-allocation trace (`mwx_image_trace`, default 0). Appends to
	// mwx-logs\image_trace.log with the time since start and the thread id. Nothing is
	// written when the dvar is off, so a normal build costs one dvar lookup per call.
	bool trace_enabled();
	void trace(const char* fmt, ...);
	double elapsed_ms();
}
