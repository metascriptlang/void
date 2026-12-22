#ifndef VOID_GLTF_OFF_FRAME_CHECK_H
#define VOID_GLTF_OFF_FRAME_CHECK_H

#include <stdint.h>

// The URL of a .glb made here: `meshes` grids of `side` by `side` vertices with normals and UVs.
const char *voidCheckLargeGlb(int32_t meshes, int32_t side);
// The URL of a .glb whose document ends before its JSON does.
const char *voidCheckCutGlb(void);
void voidCheckWatchWarnings(void);
// How often the page was told that glTF files are decoded on the frame.
int32_t voidCheckFrameWarnings(void);
int32_t voidCheckGltfWorkers(void);
// Fails the Worker at work on a document as the browser does, if there is one.
int32_t voidCheckStopGltfWorker(void);
// From now on the page starts no Worker, as under a policy that allows none.
void voidCheckBlockWorkers(void);

#endif
