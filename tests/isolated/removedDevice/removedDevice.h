#pragma once
#include <stdint.h>

// Takes away the device `resource` lives on, as a driver reset does; 1 when it did.
int32_t removeDeviceOf(uint64_t resource);
int32_t eventIsSetWithin(uint64_t event, uint32_t milliseconds);
