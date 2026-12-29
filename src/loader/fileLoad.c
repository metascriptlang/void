#include <emscripten.h>

#include "fileLoad.h"

// An EM_JS function called from another unit does not link under LTO ("undefined symbol"), so each
// has a C function in front.
EM_JS_DEPS(voidFileLoad, "$UTF8ToString,$stringToUTF8");

// A request that got no answer is sent again, as Babylon does (Misc/retryStrategy.ts:6-22); an HTTP
// status is an answer. The body is read by chunks for its progress (three.js FileLoader.js:159-197).
// The total may be the length of a compressed body: from another origin a page cannot see that it is
// (Godot http_client_web.cpp:154-164), so once more arrives than the total the last ratio stands, and
// only a file that is all there answers 1. A server that sends nothing for the file's timeout did not
// answer either.
EM_JS(void, voidFilesOpen, (void), {
	if (Module.voidFiles) return;
	const files = Module.voidFiles = { running: 0, inFlight: 0, waiting: [], next: 0, byId: new Map() };
	const body = async (file, response, heard) => {
		const spelled = response.headers.get('content-encoding') ? 0 : response.headers.get('content-length');
		const total = Number(response.headers.get('x-file-size') || spelled) || 0;
		if (!response.body) return response.arrayBuffer();
		const reader = response.body.getReader();
		let bytes = new Uint8Array(total || 65536);
		let received = 0;
		for (;;) {
			const { done, value } = await reader.read();
			if (done) break;
			heard();
			if (received + value.length > bytes.length) {
				const grown = new Uint8Array(Math.max(bytes.length * 2, received + value.length));
				grown.set(bytes.subarray(0, received));
				bytes = grown;
			}
			bytes.set(value, received);
			received += value.length;
			if (received < total) file.progress = received / total;
		}
		return received === bytes.length ? bytes.buffer : bytes.buffer.slice(0, received);
	};
	const load = async (file) => {
		const store = /^(data|blob):/i.test(file.url) ? null : files.store;
		const keptCopy = async () => {
			const kept = store && await store.take(file.url);
			if (kept) file.type = kept.type;
			return kept && kept.bytes;
		};
		// A file beside the page is asked for first, so a new version of the page is seen; natively a
		// path always reads the current file too.
		if (store && file.cache === 'default' && /^https?:/i.test(file.url)) {
			const kept = await keptCopy();
			if (kept) return kept;
		}
		for (let attempt = 0; ; attempt++) {
			if (file.dropped) throw new Error('dropped');
			const request = file.request = new AbortController();
			let silence = 0;
			const heard = () => { clearTimeout(silence); silence = setTimeout(() => request.abort(), file.timeout); };
			heard();
			try {
				const response = await fetch(file.url, { mode: 'cors', credentials: file.credentials, headers: file.headers, cache: file.cache, signal: request.signal });
				if (!response.ok) { file.status = response.status; throw new Error('HTTP ' + response.status); }
				file.type = response.headers.get('content-type') || "";
				const bytes = await body(file, response, heard);
				if (store) store.keep(file.url, file.type, bytes);
				return bytes;
			} catch (error) {
				clearTimeout(silence);
				if (!file.dropped && (!file.status || file.status > 499)) {
					const kept = await keptCopy();
					if (kept) return kept;
				}
				if (file.status || file.dropped || attempt >= file.retries) throw error;
				await new Promise((again) => setTimeout(again, file.retryDelay * 2 ** attempt));
			} finally { clearTimeout(silence); }
		}
	};
	files.run = (file) => {
		files.running++;
		load(file)
			.then((bytes) => { file.bytes = bytes; file.progress = 1; file.state = 1; file.arrived(file); },
				(error) => { file.state = 2; file.refused(error); })
			.finally(() => { files.running--; files.pump(); if (Module.voidFileSettled) Module.voidFileSettled(); });
	};
	files.pump = () => {
		while (files.waiting.length && files.running < files.inFlight) files.run(files.waiting.shift());
	};
	files.add = (url) => {
		const id = ++files.next;
		const file = { id, url, state: 0, status: 0, progress: 0, type: "", bytes: null, dropped: false, request: null };
		file.body = new Promise((arrived, refused) => { file.arrived = arrived; file.refused = refused; });
		file.body.catch(() => {});
		files.byId.set(id, file);
		return file;
	};
});

// The files useHttpFiles keeps in a browser: a Cache the page opens (transformers.js cache.js:59-71,
// hub.js:106-124 @26ad3dd0b), filled with a Response of our own, since a Cache refuses `Vary: *`. Its
// twin `.used` holds an empty entry per file with its size, put again on each use, so its order is the
// order of use. pageStore.jms is the same for --target=js.
EM_JS(void, voidFilesStore, (const char *namePointer, double maxBytes), {
	const files = Module.voidFiles;
	const name = UTF8ToString(Number(namePointer));
	const useName = name + '.used';
	let warned = false;
	const warn = (why) => {
		if (!warned) console.warn('useHttpFiles: files are not kept, ' + why);
		warned = true;
	};
	if (!name) { files.store = null; return; }
	if (typeof caches === 'undefined') { files.store = null; warn('a page needs https or localhost for it'); return; }
	const open = () => Promise.all([caches.open(name), caches.open(useName)]).catch((error) => { warn(error.message); return null; });
	let opened = open();
	let total = -1;
	let trimming = Promise.resolve();
	const writing = new Map();
	const note = (used, url, size) => used.put(url, new Response(null, { headers: { 'x-file-size': String(size) } }));
	const sizeOf = (entry) => Number(entry.headers.get('x-file-size'));
	const trim = async (kept, used) => {
		const urls = await used.keys();
		const sizes = await Promise.all(urls.map(async (url) => { const entry = await used.match(url); return entry ? sizeOf(entry) : 0; }));
		total = sizes.reduce((sum, size) => sum + size, 0);
		if (total <= maxBytes) return;
		for (let i = 0; i < urls.length && total > maxBytes / 2; i++) {
			await kept.delete(urls[i]);
			await used.delete(urls[i]);
			total -= sizes[i];
		}
	};
	const write = async (url, entry, before) => {
		if (before) await before.done;
		const both = await opened;
		if (!both || writing.get(url) !== entry) return;
		const [kept, used] = both;
		const { bytes, type } = entry;
		try {
			await note(used, url, bytes.byteLength);
			await kept.put(url, new Response(bytes, { headers: { 'content-type': type } }));
			if (maxBytes <= 0) return;
			total += bytes.byteLength;
			if (total < bytes.byteLength || total > maxBytes) {
				trimming = trimming.then(() => trim(kept, used));
				await trimming;
			}
		} catch (error) {
			warn(error.name + ': ' + error.message);
			await Promise.allSettled([kept.delete(url), used.delete(url)]);
		}
	};
	files.store = {
		async take(url) {
			const coming = writing.get(url);
			if (coming) return coming;
			try {
				const both = await opened;
				const found = both && await both[0].match(url);
				if (!found) return null;
				const bytes = await found.arrayBuffer();
				note(both[1], url, bytes.byteLength).catch(() => {});
				return { bytes, type: found.headers.get('content-type') || "" };
			} catch (error) { return null; }
		},
		keep(url, type, bytes) {
			const before = writing.get(url);
			const entry = { type, bytes, done: null };
			writing.set(url, entry);
			entry.done = write(url, entry, before).finally(() => { if (writing.get(url) === entry) writing.delete(url); });
		},
		async clear() {
			writing.clear();
			await Promise.allSettled([caches.delete(name), caches.delete(useName)]);
			opened = open();
			total = -1;
		},
	};
});
void voidFilesKeep(const char *name, double maxBytes) {
	voidFilesOpen();
	voidFilesStore(name, maxBytes);
}

EM_JS(void, jsVoidFilesClear, (void), {
	const files = Module.voidFiles;
	files.clearing = (files.clearing || 0) + 1;
	Promise.resolve(files.store && files.store.clear()).finally(() => { files.clearing--; });
});
void voidFilesClear(void) { voidFilesOpen(); jsVoidFilesClear(); }

EM_JS(int32_t, jsVoidFilesClearing, (void), { return Module.voidFiles.clearing || 0; });
int32_t voidFilesClearing(void) { return jsVoidFilesClearing(); }

EM_JS(int32_t, voidFileFetch, (const char *url, int32_t queued, int32_t inFlight, int32_t retries, int32_t retryDelay, int32_t revalidate, const char *headers, const char *credentials, int32_t timeout), {
	const files = Module.voidFiles;
	const file = files.add(UTF8ToString(Number(url)));
	file.retries = retries;
	file.retryDelay = retryDelay;
	file.headers = UTF8ToString(Number(headers)).split('\n').filter(Boolean).map((line) => [line.slice(0, line.indexOf(':')), line.slice(line.indexOf(':') + 1)]);
	file.credentials = UTF8ToString(Number(credentials));
	file.timeout = timeout;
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

int32_t voidFileStart(const char *url, int32_t queued, int32_t inFlight, int32_t retries, int32_t retryDelay, int32_t revalidate, const char *headers, const char *credentials, int32_t timeout) {
	voidFilesOpen();
	return voidFileFetch(url, queued, inFlight, retries, retryDelay, revalidate, headers, credentials, timeout);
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
	file.dropped = true;
	if (file.request) file.request.abort();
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
