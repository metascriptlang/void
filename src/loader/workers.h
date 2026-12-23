#ifndef VOID_WORKERS_H
#define VOID_WORKERS_H

#include <stdint.h>

// `program` is the URL of a Worker's program as the packaging step built it, and `files` says in the
// page's console what it decodes. A job's state: 0 on its way, 1 answered, 2 its Worker stopped on it
// (voidJobWhy), 3 no Worker takes it.
int32_t voidJob(const char *program, const char *files, const char *codecs);
void voidJobNumber(int32_t job, double number);
void voidJobText(int32_t job, const char *text);
void voidJobFile(int32_t job, int32_t file);
void voidJobSend(int32_t job);
int32_t voidJobState(int32_t job);
const char *voidJobWhy(int32_t job);
int32_t voidJobCount(int32_t job);
void voidJobNumbers(int32_t job, double *to);
// The next `size` bytes of the answer.
void voidJobTake(int32_t job, uint8_t *to, int32_t size);
void voidJobDrop(int32_t job);

#endif
