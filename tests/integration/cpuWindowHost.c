// On macOS cpuWindowHost.m includes this file and adds the window's half.
#if !defined(__APPLE__) || defined(CPU_WINDOW_HOST_MAC)
#include "cpuWindowHost.h"

#include <stdio.h>
#include <stdlib.h>

static uint32_t *s_pixels;
static int s_width;
static int s_height;

static void keep(const uint8_t *bgrx, int stride, int width, int height) {
	free(s_pixels);
	s_pixels = malloc((size_t)width * (size_t)height * 4);
	s_width = width;
	s_height = height;
	for (int y = 0; y < height; y++) {
		for (int x = 0; x < width; x++) {
			const uint8_t *p = bgrx + y * stride + x * 4;
			s_pixels[y * width + x] = (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
		}
	}
}

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static HWND window(void) { return FindWindowW(NULL, L"Void"); }

int cpuHostCapture(void) {
	HWND hwnd = window();
	RECT client;
	if (hwnd == NULL || !GetClientRect(hwnd, &client) || client.right <= 0) return 0;
	// The screen itself, so what the compositor shows is judged and not Void's own bitmap.
	POINT at = {0, 0};
	ClientToScreen(hwnd, &at);
	BITMAPINFO info = {0};
	info.bmiHeader.biSize = sizeof info.bmiHeader;
	info.bmiHeader.biWidth = client.right;
	info.bmiHeader.biHeight = -client.bottom;
	info.bmiHeader.biPlanes = 1;
	info.bmiHeader.biBitCount = 32;
	HDC screen = GetDC(NULL), memory = CreateCompatibleDC(screen);
	uint8_t *bits = NULL;
	HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
	HGDIOBJ before = SelectObject(memory, bitmap);
	const BOOL copied = BitBlt(memory, 0, 0, client.right, client.bottom, screen, at.x, at.y, SRCCOPY);
	GdiFlush();
	if (copied) keep(bits, client.right * 4, client.right, client.bottom);
	SelectObject(memory, before);
	DeleteObject(bitmap);
	DeleteDC(memory);
	ReleaseDC(NULL, screen);
	return copied ? 1 : 0;
}

void cpuHostClick(int x, int y) {
	PostMessageW(window(), WM_MOUSEMOVE, 0, MAKELPARAM(x, y));
	PostMessageW(window(), WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(x, y));
	PostMessageW(window(), WM_LBUTTONUP, 0, MAKELPARAM(x, y));
}

void cpuHostResize(int width, int height) {
	RECT outer, client;
	GetWindowRect(window(), &outer);
	GetClientRect(window(), &client);
	SetWindowPos(window(), HWND_TOPMOST, 0, 0, outer.right - outer.left - client.right + width,
		outer.bottom - outer.top - client.bottom + height, SWP_NOMOVE | SWP_NOACTIVATE);
}
#elif defined(__linux__)
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/XTest.h>
#include <string.h>

// A connection of its own, as another program has.
static Display *display(void) {
	static Display *d;
	if (d == NULL) d = XOpenDisplay(NULL);
	return d;
}

static Window titled(Window under) {
	char *name = NULL;
	const int found = XFetchName(display(), under, &name) && name != NULL && strcmp(name, "Void") == 0;
	if (name != NULL) XFree(name);
	if (found) return under;
	Window root, parent, *children = NULL, hit = 0;
	unsigned count = 0;
	if (!XQueryTree(display(), under, &root, &parent, &children, &count)) return 0;
	for (unsigned i = 0; i < count && hit == 0; i++) hit = titled(children[i]);
	if (children != NULL) XFree(children);
	return hit;
}

static Window window(void) { return titled(DefaultRootWindow(display())); }

int cpuHostCapture(void) {
	const Window w = window();
	XWindowAttributes at;
	if (w == 0 || !XGetWindowAttributes(display(), w, &at) || at.map_state != IsViewable) return 0;
	Window child;
	int x, y;
	XTranslateCoordinates(display(), w, at.root, 0, 0, &x, &y, &child);
	XImage *image = XGetImage(display(), at.root, x, y, (unsigned)at.width, (unsigned)at.height, AllPlanes, ZPixmap);
	if (image == NULL) return 0;
	keep((const uint8_t *)image->data, image->bytes_per_line, at.width, at.height);
	XDestroyImage(image);
	return 1;
}

void cpuHostClick(int x, int y) {
	const Window w = window();
	Window child;
	int rootX, rootY;
	XTranslateCoordinates(display(), w, DefaultRootWindow(display()), x, y, &rootX, &rootY, &child);
	XTestFakeMotionEvent(display(), -1, rootX, rootY, CurrentTime);
	XTestFakeButtonEvent(display(), 1, True, CurrentTime);
	XTestFakeButtonEvent(display(), 1, False, CurrentTime);
	XFlush(display());
}

void cpuHostResize(int width, int height) {
	XResizeWindow(display(), window(), (unsigned)width, (unsigned)height);
	XFlush(display());
}
#endif

int cpuHostWidth(void) { return s_width; }
int cpuHostHeight(void) { return s_height; }

int cpuHostPixel(int x, int y) {
	if (x < 0 || y < 0 || x >= s_width || y >= s_height) return -1;
	return (int)s_pixels[y * s_width + x];
}

void cpuHostSave(const char *path) {
	FILE *f = fopen(path, "wb");
	if (f == NULL) return;
	fprintf(f, "P6\n%d %d\n255\n", s_width, s_height);
	for (int i = 0; i < s_width * s_height; i++) {
		const uint8_t rgb[3] = {(uint8_t)(s_pixels[i] >> 16), (uint8_t)(s_pixels[i] >> 8), (uint8_t)s_pixels[i]};
		fwrite(rgb, 1, 3, f);
	}
	fclose(f);
}
#endif
