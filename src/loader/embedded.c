#include "embedded.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
	const char *url;
	const uint8_t *bytes;
	int32_t size;
} VoidEmbedded;

static VoidEmbedded *files;
static int32_t count;
static int32_t capacity;

static const VoidEmbedded *find(const char *url) {
	for (int32_t i = 0; i < count; i++) {
		if (strcmp(files[i].url, url) == 0) return &files[i];
	}
	return NULL;
}

// Called before main by each embedded file (embedded.ms), so one thread runs.
void voidEmbeddedAdd(const char *url, const uint8_t *bytes, int32_t size) {
	if (find(url) != NULL) return;
	if (count == capacity) {
		capacity = capacity == 0 ? 16 : capacity * 2;
		files = realloc(files, (size_t)capacity * sizeof *files);
		if (files == NULL) abort();
	}
	files[count++] = (VoidEmbedded){ url, bytes, size };
}

int32_t voidEmbeddedSize(const char *url) {
	const VoidEmbedded *file = find(url);
	return file == NULL ? -1 : file->size;
}

const uint8_t *voidEmbeddedBytes(const char *url) {
	const VoidEmbedded *file = find(url);
	return file == NULL ? NULL : file->bytes;
}

void voidEmbeddedCopy(const char *url, uint8_t *bytes) {
	const VoidEmbedded *file = find(url);
	if (file != NULL) memcpy(bytes, file->bytes, (size_t)file->size);
}
