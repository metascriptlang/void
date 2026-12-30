#pragma once
#include <stdint.h>

// One SceneKit scene that shows a frame's draws in order, a node each. Only calls the watchOS SDK
// declares. A frame is voidSceneClear, then for each draw voidSceneDraw and what it reads, then
// voidSceneClose. Every call comes on the main thread.

// Drops every draw before it.
void voidSceneClear(float r, float g, float b, float a);
void voidSceneProgram(uint32_t pipeline, const char *vertex, const char *fragment);

// The rectangle that later draws keep to, in clip space.
void voidSceneClip(float left, float bottom, float right, float top);

// `vertices` holds one instance's vertex ids; `rows` instances of them, at most `room`, are drawn.
void voidSceneDraw(uint32_t pipeline, const int32_t *vertices, int32_t count, int32_t rows, int32_t room);
// The bytes of a uniform struct of `size` bytes, of which the first `length` are given.
void voidSceneBytes(const char *name, const uint8_t *bytes, int32_t length, int32_t size);
// `change` differs whenever the texels of `texture` do. Channels: 1 grey, 4 RGBA, -4 BGRA.
void voidSceneImage(
	int32_t slot, uint32_t texture, uint32_t change, const uint8_t *texels, int32_t width, int32_t height,
	int32_t channels, int32_t nearest, int32_t repeatU, int32_t repeatV);
void voidSceneClose(void);

// Not on a watch: draws the scene with SCNRenderer and leaves its pixels in `out`, R G B A, top row
// first.
void voidSceneRead(uint8_t *out, int32_t width, int32_t height);

// The SCNScene and the SCNNode of its camera, for the shell.
void *voidSceneObject(void);
void *voidSceneEye(void);
