#ifndef VOID_GLTF_WORKERS_H
#define VOID_GLTF_WORKERS_H

#include <stdint.h>

// `program` is the URL of gltfWorker.ms as the packaging step built it. A job's state: 0 on its way, 1
// answered, 2 its Worker stopped on it (voidGltfJobWhy), 3 no Worker takes it.
int32_t voidGltfJob(const char *program, const char *codecs, int32_t materials);
void voidGltfJobText(int32_t job, const char *text);
void voidGltfJobFile(int32_t job, int32_t file);
void voidGltfJobSend(int32_t job);
int32_t voidGltfJobState(int32_t job);
const char *voidGltfJobWhy(int32_t job);
int32_t voidGltfJobCount(int32_t job);
void voidGltfJobNumbers(int32_t job, double *to);
// The next `size` bytes of the answer.
void voidGltfJobTake(int32_t job, uint8_t *to, int32_t size);
void voidGltfJobDrop(int32_t job);

#endif
