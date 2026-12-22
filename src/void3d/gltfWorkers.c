#include <emscripten.h>

#include "gltfWorkers.h"

EM_JS_DEPS(voidGltfWorkers, "$UTF8ToString,$stringToUTF8");

// Babylon's AutoReleaseWorkerPool (Misc/workerPool.ts:113-231 @dafb8b0) with its numbers: a Worker is
// hired while the others are busy, up to half the processors and four (dracoCodec.ts:51-58), and let go,
// with its memory, after a second without work. One that never started leaves its document to the others,
// and when it was the only one every document goes to the frame, now and later.
EM_JS(void, voidGltfPoolOpen, (const char *program), {
	if (Module.voidGltf) return;
	const at = UTF8ToString(Number(program));
	const pool = Module.voidGltf = { jobs: new Map(), next: 0, workers: [], waiting: [], off: false, from: '' };
	let most = Math.max(1, Math.min(4, (navigator.hardwareConcurrency || 2) >> 1));
	const toFrame = (why) => {
		pool.off = true;
		for (const job of pool.waiting.splice(0)) job.state = 3;
		console.warn('void: glTF files are decoded on the frame, ' + why);
	};
	const letGo = (worker) => {
		clearTimeout(worker.leaving);
		pool.workers.splice(pool.workers.indexOf(worker), 1);
		if (worker.thread) worker.thread.terminate();
	};
	const lose = (worker, why) => {
		if (!pool.workers.includes(worker)) return;
		letGo(worker);
		if (worker.started) {
			if (worker.job) {
				worker.job.state = 2;
				worker.job.why = why;
			}
		} else {
			pool.waiting.unshift(worker.job);
			most = pool.workers.length;
			if (!most) return toFrame(why);
		}
		pool.pump();
	};
	const give = (worker) => {
		const parts = worker.job.parts.map((part) => part.slice(0));
		worker.job.parts = [];
		worker.thread.postMessage({ materials: worker.job.materials, parts }, parts);
	};
	const hear = (worker, said) => {
		if (!pool.workers.includes(worker)) return;
		if (said.stopped) return lose(worker, said.stopped);
		if (said.codecs) {
			const lacking = worker.job.codecs.find((codec) => !said.codecs.includes(codec));
			if (lacking !== undefined) return lose(worker, 'the Worker has no decoder named "' + lacking + '"');
			worker.started = true;
			return give(worker);
		}
		Object.assign(worker.job, { numbers: said.numbers, bytes: said.bytes, state: 1 });
		worker.job = null;
		worker.leaving = setTimeout(() => letGo(worker), 1000);
		pool.pump();
	};
	const start = (worker) => {
		try {
			worker.thread = new Worker(pool.from);
		} catch (error) {
			return lose(worker, String(error));
		}
		worker.thread.onmessage = (message) => hear(worker, message.data);
		worker.thread.onerror = (event) => {
			event.preventDefault();
			lose(worker, event.message || 'no Worker starts from ' + at);
		};
	};
	pool.pump = () => {
		while (pool.waiting.length) {
			let worker = pool.workers.find((one) => !one.job);
			if (!worker) {
				if (pool.workers.length >= most) return;
				worker = { thread: null, started: false, job: null, leaving: 0 };
				pool.workers.push(worker);
			}
			clearTimeout(worker.leaving);
			worker.job = pool.waiting.shift();
			if (worker.started) give(worker); else start(worker);
		}
	};
	if (at.endsWith('.ms')) return toFrame('the page was not packaged with their Worker (docs/ASSETS.md)');
	const url = new URL(at, document.baseURI);
	// A page may start a script of its own origin alone; a script of its own may import another's.
	pool.from = url.origin === location.origin ? url.href
		: URL.createObjectURL(new Blob(['importScripts(' + JSON.stringify(url.href) + ')'], { type: 'text/javascript' }));
});

EM_JS(int32_t, jsVoidGltfJob, (const char *codecs, int32_t materials), {
	const pool = Module.voidGltf;
	const job = ++pool.next;
	const named = UTF8ToString(Number(codecs)).split('\n').slice(0, -1);
	pool.jobs.set(job, { state: 0, why: "", codecs: named, materials, parts: [], numbers: null, bytes: null, at: 0 });
	return job;
});
int32_t voidGltfJob(const char *program, const char *codecs, int32_t materials) {
	voidGltfPoolOpen(program);
	return jsVoidGltfJob(codecs, materials);
}

EM_JS(void, jsVoidGltfJobText, (int32_t job, const char *text), {
	Module.voidGltf.jobs.get(job).parts.push(new TextEncoder().encode(UTF8ToString(Number(text))).buffer);
});
void voidGltfJobText(int32_t job, const char *text) { jsVoidGltfJobText(job, text); }

EM_JS(void, jsVoidGltfJobFile, (int32_t job, int32_t file), {
	Module.voidGltf.jobs.get(job).parts.push(Module.voidFiles.byId.get(file).bytes);
});
void voidGltfJobFile(int32_t job, int32_t file) { jsVoidGltfJobFile(job, file); }

EM_JS(void, jsVoidGltfJobSend, (int32_t id), {
	const pool = Module.voidGltf;
	const job = pool.jobs.get(id);
	if (pool.off) {
		job.state = 3;
		return;
	}
	pool.waiting.push(job);
	pool.pump();
});
void voidGltfJobSend(int32_t job) { jsVoidGltfJobSend(job); }

EM_JS(int32_t, jsVoidGltfJobState, (int32_t job), { return Module.voidGltf.jobs.get(job).state; });
int32_t voidGltfJobState(int32_t job) { return jsVoidGltfJobState(job); }

EM_JS(void, jsVoidGltfJobWhy, (int32_t job, char *out, int32_t capacity), {
	stringToUTF8(Module.voidGltf.jobs.get(job).why, out, capacity);
});
const char *voidGltfJobWhy(int32_t job) {
	static char why[1024];
	jsVoidGltfJobWhy(job, why, (int32_t)sizeof why);
	return why;
}

EM_JS(int32_t, jsVoidGltfJobCount, (int32_t job), { return Module.voidGltf.jobs.get(job).numbers.byteLength / 8; });
int32_t voidGltfJobCount(int32_t job) { return jsVoidGltfJobCount(job); }

EM_JS(void, jsVoidGltfJobNumbers, (int32_t job, double *to), {
	HEAPU8.set(new Uint8Array(Module.voidGltf.jobs.get(job).numbers), Number(to));
});
void voidGltfJobNumbers(int32_t job, double *to) { jsVoidGltfJobNumbers(job, to); }

EM_JS(void, jsVoidGltfJobTake, (int32_t id, uint8_t *to, int32_t size), {
	const job = Module.voidGltf.jobs.get(id);
	HEAPU8.set(new Uint8Array(job.bytes, job.at, size), Number(to));
	job.at += size;
});
void voidGltfJobTake(int32_t job, uint8_t *to, int32_t size) { jsVoidGltfJobTake(job, to, size); }

EM_JS(void, jsVoidGltfJobDrop, (int32_t id), {
	const pool = Module.voidGltf;
	const at = pool.waiting.indexOf(pool.jobs.get(id));
	if (at >= 0) pool.waiting.splice(at, 1);
	pool.jobs.delete(id);
});
void voidGltfJobDrop(int32_t job) { jsVoidGltfJobDrop(job); }
