#ifndef VOID_GLTF_WORKER_H
#define VOID_GLTF_WORKER_H

#include <stdint.h>

// Tells the page which codecs this program has and waits for documents; does not return. Each message
// runs voidGltfWork (gltfWorker.ms), which reads what was asked: the document's URL, its bytes, then the
// name and the bytes of each buffer file it was handed.
void voidGltfServe(const char *codecs);
int32_t voidGltfAskedParts(void);
int32_t voidGltfAskedMaterials(void);
int32_t voidGltfAskedSize(int32_t part);
void voidGltfAskedTake(int32_t part, uint8_t *to);
// The answer: bytes as often as there are some, then the numbers, which send it.
void voidGltfGive(const uint8_t *from, int32_t size);
void voidGltfAnswer(const double *numbers, int32_t count);

#endif
