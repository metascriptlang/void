#include <emscripten.h>

#include "fileLoad.h"

// An EM_JS function called from another unit does not link under LTO ("undefined symbol"), so each
// has a C function in front.
EM_JS_DEPS(voidFileLoad, "$UTF8ToString,$stringToUTF8");

// A request that got no answer is sent again, as Babylon does (Misc/retryStrategy.ts:6-22); an HTTP
// status is an answer. The body is read by chunks for its progress (three.js FileLoader.js:159-197).
EM_JS(void, voidFilesOpen, (void), {
	if (Module.voidFiles) return;
	const files = Module.voidFiles = { running: 0, inFlight: 0, waiting: [], next: 0, byId: new Map() };
	const body = async (file, response) => {
		const total = Number(response.headers.get('content-length')) || 0;
		if (!response.body || !total || response.headers.get('content-encoding')) return response.arrayBuffer();
		const reader = response.body.getReader();
		let bytes = new Uint8Array(total);
		let received = 0;
		for (;;) {
			const { done, value } = await reader.read();
			if (done) break;
			if (received + value.length > bytes.length) {
				const grown = new Uint8Array(Math.max(bytes.length * 2, received + value.length));
				grown.set(bytes.subarray(0, received));
				bytes = grown;
			}
			bytes.set(value, received);
			received += value.length;
			file.progress = Math.min(received / total, 1);
		}
		return received === bytes.length ? bytes.buffer : bytes.buffer.slice(0, received);
	};
	const load = async (file) => {
		for (let attempt = 0; ; attempt++) {
			let response = null;
			try {
				response = await fetch(file.url, { mode: 'cors', credentials: 'same-origin', cache: file.cache, signal: file.abort.signal });
				if (!response.ok) { file.status = response.status; throw new Error('HTTP ' + response.status); }
				file.type = response.headers.get('content-type') || "";
				return await body(file, response);
			} catch (error) {
				if (file.status || file.abort.signal.aborted || attempt >= file.retries) throw error;
				await new Promise((again) => setTimeout(again, file.retryDelay * 2 ** attempt));
				if (file.abort.signal.aborted) throw error;
			}
		}
	};
	files.run = (file) => {
		files.running++;
		load(file)
			.then((bytes) => { file.bytes = bytes; file.progress = 1; file.state = 1; file.arrived(file); },
				(error) => { file.state = 2; file.refused(error); })
			.finally(() => { files.running--; files.pump(); });
	};
	files.pump = () => {
		while (files.waiting.length && files.running < files.inFlight) files.run(files.waiting.shift());
	};
	files.add = (url) => {
		const id = ++files.next;
		const file = { id, url, state: 0, status: 0, progress: 0, type: "", bytes: null, abort: new AbortController() };
		file.body = new Promise((arrived, refused) => { file.arrived = arrived; file.refused = refused; });
		file.body.catch(() => {});
		files.byId.set(id, file);
		return file;
	};
});

EM_JS(int32_t, voidFileFetch, (const char *url, int32_t queued, int32_t inFlight, int32_t retries, int32_t retryDelay, int32_t revalidate), {
	const files = Module.voidFiles;
	const file = files.add(UTF8ToString(Number(url)));
	file.retries = retries;
	file.retryDelay = retryDelay;
	file.cache = revalidate ? 'no-cache' : 'default';
	if (queued) {
		files.inFlight = inFlight;
		files.waiting.push(file);
		files.pump();
	} else {
		files.run(file);
	}
	return file.id;
});

int32_t voidFileStart(const char *url, int32_t queued, int32_t inFlight, int32_t retries, int32_t retryDelay, int32_t revalidate) {
	voidFilesOpen();
	return voidFileFetch(url, queued, inFlight, retries, retryDelay, revalidate);
}

EM_JS(void, jsVoidFileHurry, (int32_t id), {
	const files = Module.voidFiles;
	const file = files.byId.get(id);
	const at = files.waiting.indexOf(file);
	if (at < 0) return;
	files.waiting.splice(at, 1);
	files.run(file);
});
void voidFileHurry(int32_t id) { jsVoidFileHurry(id); }

EM_JS(int32_t, jsVoidFileState, (int32_t id), {
	return Module.voidFiles.byId.get(id).state;
});
int32_t voidFileState(int32_t id) { return jsVoidFileState(id); }

EM_JS(int32_t, jsVoidFileHttpStatus, (int32_t id), {
	return Module.voidFiles.byId.get(id).status;
});
int32_t voidFileHttpStatus(int32_t id) { return jsVoidFileHttpStatus(id); }

EM_JS(double, jsVoidFileProgress, (int32_t id), {
	return Module.voidFiles.byId.get(id).progress;
});
double voidFileProgress(int32_t id) { return jsVoidFileProgress(id); }

EM_JS(int32_t, jsVoidFileSize, (int32_t id), {
	return Module.voidFiles.byId.get(id).bytes.byteLength;
});
int32_t voidFileSize(int32_t id) { return jsVoidFileSize(id); }

EM_JS(void, jsVoidFileCopy, (int32_t id, uint8_t *bytes), {
	HEAPU8.set(new Uint8Array(Module.voidFiles.byId.get(id).bytes), Number(bytes));
});
void voidFileCopy(int32_t id, uint8_t *bytes) { jsVoidFileCopy(id, bytes); }

EM_JS(void, jsVoidFileDrop, (int32_t id), {
	const files = Module.voidFiles;
	const file = files.byId.get(id);
	files.byId.delete(id);
	const at = files.waiting.indexOf(file);
	if (at >= 0) files.waiting.splice(at, 1);
	file.abort.abort();
});
void voidFileDrop(int32_t id) { jsVoidFileDrop(id); }

// The File API's object URLs: the Blob copies the bytes, so the app may change its own afterwards.
EM_JS(void, voidObjectUrlWrite, (const uint8_t *bytes, int32_t size, char *out, int32_t capacity), {
	const blob = new Blob([HEAPU8.slice(Number(bytes), Number(bytes) + size)]);
	stringToUTF8(URL.createObjectURL(blob), out, capacity);
});

EM_JS(void, jsVoidObjectUrlRevoke, (const char *url), {
	URL.revokeObjectURL(UTF8ToString(url));
});
void voidObjectUrlRevoke(const char *url) { jsVoidObjectUrlRevoke(url); }

// "blob:" + the page's origin + "/" + a UUID; the caller copies it before the next call.
static char objectUrl[2048];

const char *voidObjectUrlMake(const uint8_t *bytes, int32_t size) {
	voidObjectUrlWrite(bytes, size, objectUrl, (int32_t)sizeof objectUrl);
	return objectUrl;
}
