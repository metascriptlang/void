#include "instructions.h"

#if defined(__APPLE__)
#include <libproc.h>
#include <unistd.h>

int64_t instructionsRetired(void) {
	struct rusage_info_v4 used;
	if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&used) != 0) return 0;
	return (int64_t)used.ri_instructions;
}
#elif defined(__linux__)
#include <linux/perf_event.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

int64_t instructionsRetired(void) {
	static int counter = -1;
	if (counter < 0) {
		struct perf_event_attr asked;
		memset(&asked, 0, sizeof asked);
		asked.type = PERF_TYPE_HARDWARE;
		asked.size = sizeof asked;
		asked.config = PERF_COUNT_HW_INSTRUCTIONS;
		asked.exclude_kernel = 1;
		counter = (int)syscall(SYS_perf_event_open, &asked, 0, -1, -1, 0);
	}
	int64_t count = 0;
	return counter >= 0 && read(counter, &count, sizeof count) == sizeof count ? count : 0;
}
#else
int64_t instructionsRetired(void) { return 0; }
#endif
