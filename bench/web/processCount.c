// processCount <pid>...: a line for each process still running: its pid, then the instructions and the
// CPU cycles it has retired since it started. macOS only.
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>

int main(int count, char **words) {
	for (int i = 1; i < count; i++) {
		struct rusage_info_v4 usage;
		if (proc_pid_rusage(atoi(words[i]), RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0) { continue; }
		printf("%s %llu %llu\n", words[i], usage.ri_instructions, usage.ri_cycles);
	}
	return 0;
}
