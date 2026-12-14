#pragma once

// A host whose thread also runs another GL user brackets each device operation with these, so its
// context is current only during Void's work (src/platform/linux/window.c voidLinuxUseBegin).
void oglSetUseHooks(void (*begin)(void), void (*end)(void));
