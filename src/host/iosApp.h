#ifndef VOID_SOKOL_IOS_APP_H
#define VOID_SOKOL_IOS_APP_H

#include <stdbool.h>
#include <stdint.h>

// The iOS app driver (bridgeIosApp.m) as appWindow.ms reads it; the asset dir is bridgeIos.m's.
bool voidIosValid(void);
int voidIosWidth(void);
int voidIosHeight(void);
float voidIosScale(void);
float voidIosDisplayRate(void);
uint32_t voidIosModifiers(void);
const char *voidIosAssetDir(void);
uint64_t voidIosFrameCount(void);
// The display link's frame interval, as sokol_app reports it on iOS.
double voidIosFrameDuration(void);

// `handler` gets the NSURL * of each URL that opens the app and the webpageURL of each web link
// that continues in it, on the main thread. UIKit also sends the launch URL here, so set it before
// voidRun. Without a handler the app answers UIKit that it did not take the URL.
void voidIosSetUrlHandler(void (*handler)(void *url));

#endif
