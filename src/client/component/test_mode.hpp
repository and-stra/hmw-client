#pragma once

namespace test_mode
{
	// True when the process was started with `-mwx-test` on the command line. The automated
	// runners pass it; a normal start does not, so the debug/dev tools stay off (QUEUE-19 N21).
	bool is_test_run();
}
