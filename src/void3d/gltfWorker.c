#include <emscripten.h>

#include "gltfWorker.h"

EM_JS_DEPS(voidGltfWorker, "$UTF8ToString");

void voidGltfWork(void);
EMSCRIPTEN_KEEPALIVE void voidGltfWorkerWork(void) { voidGltfWork(); }

EM_JS(void, jsVoidGltfServe, (const char *codecs), {
	const work = Module.voidGltfWork = { asked: null, given: [], size: 0 };
	self.onmessage = (message) => {
		work.asked = message.data;
		_voidGltfWorkerWork();
	};
	self.postMessage({ codecs: UTF8ToString(Number(codecs)).split('\n').slice(0, -1) });
});
void voidGltfServe(const char *codecs) {
	jsVoidGltfServe(codecs);
	emscripten_exit_with_live_runtime();
}

EM_JS(int32_t, jsVoidGltfAskedParts, (void), { return Module.voidGltfWork.asked.parts.length; });
int32_t voidGltfAskedParts(void) { return jsVoidGltfAskedParts(); }

EM_JS(int32_t, jsVoidGltfAskedMaterials, (void), { return Module.voidGltfWork.asked.materials; });
int32_t voidGltfAskedMaterials(void) { return jsVoidGltfAskedMaterials(); }

EM_JS(int32_t, jsVoidGltfAskedSize, (int32_t part), { return Module.voidGltfWork.asked.parts[part].byteLength; });
int32_t voidGltfAskedSize(int32_t part) { return jsVoidGltfAskedSize(part); }

EM_JS(void, jsVoidGltfAskedTake, (int32_t part, uint8_t *to), {
	const parts = Module.voidGltfWork.asked.parts;
	HEAPU8.set(new Uint8Array(parts[part]), Number(to));
	parts[part] = null;
});
void voidGltfAskedTake(int32_t part, uint8_t *to) { jsVoidGltfAskedTake(part, to); }

EM_JS(void, jsVoidGltfGive, (const uint8_t *from, int32_t size), {
	const work = Module.voidGltfWork;
	work.given.push(HEAPU8.slice(Number(from), Number(from) + size));
	work.size += size;
});
void voidGltfGive(const uint8_t *from, int32_t size) { jsVoidGltfGive(from, size); }

EM_JS(void, jsVoidGltfAnswer, (const double *numbers, int32_t count), {
	const work = Module.voidGltfWork;
	const row = HEAPU8.slice(Number(numbers), Number(numbers) + 8 * count);
	const bytes = new Uint8Array(work.size);
	let at = 0;
	for (const part of work.given) {
		bytes.set(part, at);
		at += part.length;
	}
	work.given = [];
	work.size = 0;
	self.postMessage({ numbers: row.buffer, bytes: bytes.buffer }, [row.buffer, bytes.buffer]);
});
void voidGltfAnswer(const double *numbers, int32_t count) { jsVoidGltfAnswer(numbers, count); }
