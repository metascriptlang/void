#pragma once
#include <stdint.h>

// Instructions this process has retired, which a busy machine does not change; 0 where nothing counts them.
int64_t instructionsRetired(void);
