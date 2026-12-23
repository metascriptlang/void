#include <emscripten.h>

#include "workerServe.h"

EM_JS_DEPS(voidWorkerServe, "$UTF8ToString");

void voidWork(void);
EMSCRIPTEN_KEEPALIVE void voidWorkerWork(void) { voidWork(); }

EM_JS(void, jsVoidServe, (const char *codecs), {
	const work = Module.voidWork = { asked: null, given: [], size: 0 };
	self.onmessage = (message) => {
		work.asked = message.data;
		_voidWorkerWork();
	};
	self.postMessage({ codecs: UTF8ToString(Number(codecs)).split('\n').slice(0, -1) });
});
void voidServe(const char *codecs) {
	jsVoidServe(codecs);
	emscripten_exit_with_live_runtime();
}

EM_JS(int32_t, jsVoidAskedParts, (void), { return Module.voidWork.asked.parts.length; });
int32_t voidAskedParts(void) { return jsVoidAskedParts(); }

EM_JS(double, jsVoidAskedNumber, (int32_t at), { return Module.voidWork.asked.asked[at]; });
double voidAskedNumber(int32_t at) { return jsVoidAskedNumber(at); }

EM_JS(int32_t, jsVoidAskedSize, (int32_t part), { return Module.voidWork.asked.parts[part].byteLength; });
int32_t voidAskedSize(int32_t part) { return jsVoidAskedSize(part); }

EM_JS(void, jsVoidAskedTake, (int32_t part, uint8_t *to), {
	const parts = Module.voidWork.asked.parts;
	HEAPU8.set(new Uint8Array(parts[part]), Number(to));
	parts[part] = null;
});
void voidAskedTake(int32_t part, uint8_t *to) { jsVoidAskedTake(part, to); }

EM_JS(void, jsVoidGive, (const uint8_t *from, int32_t size), {
	const work = Module.voidWork;
	work.given.push(HEAPU8.slice(Number(from), Number(from) + size));
	work.size += size;
});
void voidGive(const uint8_t *from, int32_t size) { jsVoidGive(from, size); }

EM_JS(void, jsVoidAnswer, (const double *numbers, int32_t count), {
	const work = Module.voidWork;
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
void voidAnswer(const double *numbers, int32_t count) { jsVoidAnswer(numbers, count); }
