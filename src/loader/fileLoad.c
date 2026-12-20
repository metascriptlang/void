#include <emscripten.h>

#include "fileLoad.h"

EM_JS_DEPS(voidFileLoad, "$UTF8ToString");

EM_JS(int32_t, voidFileStart, (const char *url, int32_t queued, int32_t inFlight), {
	let files = Module.voidFiles;
	if (!files) {
		files = Module.voidFiles = { running: 0, inFlight: 0, waiting: [], next: 0, byId: new Map() };
		files.run = (file) => {
			files.running++;
			fetch(file.url, { mode: 'cors', credentials: 'same-origin', signal: file.abort.signal })
				.then((response) => {
					if (!response.ok) { file.status = response.status; throw new Error('HTTP ' + response.status); }
					file.type = response.headers.get('content-type') || "";
					return response.arrayBuffer();
				})
				.then((bytes) => { file.bytes = bytes; file.state = 1; file.arrived(file); },
					(error) => { file.state = 2; file.refused(error); })
				.finally(() => { files.running--; files.pump(); });
		};
		files.pump = () => {
			while (files.waiting.length && files.running < files.inFlight) files.run(files.waiting.shift());
		};
	}
	const id = ++files.next;
	const file = { url: UTF8ToString(Number(url)), state: 0, status: 0, type: "", bytes: null, abort: new AbortController() };
	file.body = new Promise((arrived, refused) => { file.arrived = arrived; file.refused = refused; });
	file.body.catch(() => {});
	files.byId.set(id, file);
	if (queued) {
		files.inFlight = inFlight;
		files.waiting.push(file);
		files.pump();
	} else {
		files.run(file);
	}
	return id;
});

EM_JS(void, voidFileHurry, (int32_t id), {
	const files = Module.voidFiles;
	const file = files.byId.get(id);
	const at = files.waiting.indexOf(file);
	if (at < 0) return;
	files.waiting.splice(at, 1);
	files.run(file);
});

EM_JS(int32_t, voidFileState, (int32_t id), {
	return Module.voidFiles.byId.get(id).state;
});

EM_JS(int32_t, voidFileHttpStatus, (int32_t id), {
	return Module.voidFiles.byId.get(id).status;
});

EM_JS(int32_t, voidFileSize, (int32_t id), {
	return Module.voidFiles.byId.get(id).bytes.byteLength;
});

EM_JS(void, voidFileCopy, (int32_t id, uint8_t *bytes), {
	HEAPU8.set(new Uint8Array(Module.voidFiles.byId.get(id).bytes), Number(bytes));
});

EM_JS(void, voidFileDrop, (int32_t id), {
	const files = Module.voidFiles;
	const file = files.byId.get(id);
	files.byId.delete(id);
	const at = files.waiting.indexOf(file);
	if (at >= 0) files.waiting.splice(at, 1);
	file.abort.abort();
});
