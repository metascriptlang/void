#ifndef CPU_WINDOW_HOST_H
#define CPU_WINDOW_HOST_H

#include <stdint.h>

// The user of a Void window, through the system and not through Void: what the window shows, and a click.
// Reads what the window titled "Void" shows; 0 while the system cannot tell. Pixels count from its top left.
int cpuHostCapture(void);
int cpuHostWidth(void);
int cpuHostHeight(void);
// 0xRRGGBB of the last capture.
int cpuHostPixel(int x, int y);
void cpuHostSave(const char *path);
void cpuHostClick(int x, int y);
void cpuHostResize(int width, int height);

#endif
