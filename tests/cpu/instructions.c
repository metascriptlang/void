#include "instructions.h"

#if defined(__APPLE__)
#include <libproc.h>
#include <unistd.h>

int64_t instructionsRetired(void) {
	struct rusage_info_v4 used;
	if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&used) != 0) return 0;
	return (int64_t)used.ri_instructions;
}
#else
int64_t instructionsRetired(void) { return 0; }
#endif
