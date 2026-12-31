#import <Cocoa/Cocoa.h>
#include <dlfcn.h>

#define CPU_WINDOW_HOST_MAC 1
#include "cpuWindowHost.c"

static NSWindow *window(void) { return NSApp.windows.firstObject; }

typedef CGImageRef (*WindowImage)(CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption);

int cpuHostCapture(void) {
	// The SDK withholds it since macOS 15; the system still answers for a window of this process.
	WindowImage take = (WindowImage)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
	if (take == NULL || window() == nil) return 0;
	CGImageRef whole = take(CGRectNull, kCGWindowListOptionIncludingWindow, (CGWindowID)window().windowNumber,
		kCGWindowImageBoundsIgnoreFraming);
	if (whole == NULL) return 0;
	const NSSize size = window().contentView.bounds.size;
	const double scale = (double)CGImageGetWidth(whole) / window().frame.size.width;
	const int width = (int)(size.width * scale), height = (int)(size.height * scale);
	const int all = (int)CGImageGetHeight(whole);
	uint8_t *bytes = calloc((size_t)width * (size_t)height, 4);
	// The window's own colour space, so that no value is converted on the way.
	CGContextRef context = CGBitmapContextCreate(bytes, (size_t)width, (size_t)height, 8, (size_t)width * 4,
		CGImageGetColorSpace(whole), kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
	CGContextDrawImage(context, CGRectMake(0, 0, width, all), whole);
	keep(bytes, width * 4, width, height);
	CGContextRelease(context);
	CGImageRelease(whole);
	free(bytes);
	return width > 0 && height > 0;
}

void cpuHostClick(int x, int y) {
	const double scale = window().backingScaleFactor;
	const NSPoint at = NSMakePoint(x / scale, window().contentView.bounds.size.height - y / scale);
	for (NSNumber *type in @[@(NSEventTypeMouseMoved), @(NSEventTypeLeftMouseDown), @(NSEventTypeLeftMouseUp)]) {
		[NSApp postEvent:[NSEvent mouseEventWithType:(NSEventType)type.integerValue location:at modifierFlags:0
			timestamp:0 windowNumber:window().windowNumber context:nil eventNumber:0 clickCount:1 pressure:1.0] atStart:NO];
	}
}

void cpuHostResize(int width, int height) {
	const double scale = window().backingScaleFactor;
	[window() setContentSize:NSMakeSize(width / scale, height / scale)];
}
