// The Windows window of a CPU build: a DIB section and a blit, as SDL shows a window's surface
// (SDL_windowsframebuffer.c @dafe73f).
#include "backend.h"
#include "bridge.h"
#include "cpuScreen.h"
#include "windowSurface.h"
#include "appWindow.h"

#include <dwmapi.h>

static HWND s_hwnd;
static HDC s_window;
static HDC s_memory;
static HBITMAP s_bitmap;
static uint8_t *s_texels;
static int s_width;
static int s_height;

void voidWindowSurfaceCreate(HWND hwnd, int samples) {
	(void)samples;
	s_hwnd = hwnd;
	s_window = GetDC(hwnd);
	s_memory = CreateCompatibleDC(s_window);
	if (s_window == NULL || s_memory == NULL) voidFail("the Void window has no device context: %lu", GetLastError());
}

static void dropBitmap(void) {
	if (s_bitmap == NULL) return;
	DeleteDC(s_memory);
	DeleteObject(s_bitmap);
	s_memory = CreateCompatibleDC(s_window);
	s_bitmap = NULL;
}

static void fitBitmap(int width, int height) {
	if (s_bitmap != NULL && width == s_width && height == s_height) return;
	dropBitmap();
	BITMAPINFO info = {0};
	info.bmiHeader.biSize = sizeof info.bmiHeader;
	info.bmiHeader.biWidth = width;
	info.bmiHeader.biHeight = -height;
	info.bmiHeader.biPlanes = 1;
	info.bmiHeader.biBitCount = 32;
	info.bmiHeader.biCompression = BI_RGB;
	s_bitmap = CreateDIBSection(s_window, &info, DIB_RGB_COLORS, (void **)&s_texels, NULL, 0);
	if (s_bitmap == NULL) voidFail("CreateDIBSection for %dx%d failed: %lu", width, height, GetLastError());
	SelectObject(s_memory, s_bitmap);
	SetStretchBltMode(s_window, COLORONCOLOR);
	s_width = width;
	s_height = height;
}

void voidWindowDoorSetup(void) { voidCpuDoorSetup(); }

bool voidWindowAwaitFrame(void) { return true; }

void voidWindowPresent(bool modal) {
	const int width = voidCpuScreenWidth(), height = voidCpuScreenHeight();
	if (width == 0) return;
	fitBitmap(width, height);
	voidCpuCopyScreen(s_texels, (size_t)width * 4);
	// Without high DPI the window has more pixels than the picture, which DXGI stretches for the GPU backends.
	RECT client;
	GetClientRect(s_hwnd, &client);
	StretchBlt(s_window, 0, 0, client.right, client.bottom, s_memory, 0, 0, width, height, SRCCOPY);
	GdiFlush();
	// GDI has no vsync, so the compositor's frame paces the loop, and a timer where it does not run.
	if (!modal && voidPresentMode() != 1 && FAILED(DwmFlush())) Sleep(16);
}

void voidWindowSurfaceDestroy(void) {
	dropBitmap();
	DeleteDC(s_memory);
}
