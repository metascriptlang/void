#include <emscripten.h>

#include "workers.h"

EM_JS_DEPS(voidWorkers, "$UTF8ToString,$stringToUTF8");

// Babylon's AutoReleaseWorkerPool (Misc/workerPool.ts:113-231 @dafb8b0) with its numbers: a Worker is
// hired while the others are busy, up to half the processors and four (dracoCodec.ts:51-58), and let go,
// with its memory, after a second without work. One that never started leaves its job to the others, and
// when it was the only one every job of that program goes to the frame, now and later.
EM_JS(void, voidPoolOpen, (const char *program, const char *files), {
	const pools = Module.voidPools || (Module.voidPools = new Map());
	const at = UTF8ToString(Number(program));
	if (pools.has(at)) return;
	const named = UTF8ToString(Number(files));
	const pool = { workers: [], waiting: [], off: false, from: '' };
	pools.set(at, pool);
	let most = Math.max(1, Math.min(4, (navigator.hardwareConcurrency || 2) >> 1));
	const toFrame = (why) => {
		pool.off = true;
		for (const job of pool.waiting.splice(0)) job.state = 3;
		console.warn('void: ' + named + ' are decoded on the frame, ' + why);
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
		worker.thread.postMessage({ asked: worker.job.asked, parts }, parts);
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

EM_JS(int32_t, jsVoidJob, (const char *program, const char *codecs), {
	const jobs = Module.voidJobs || (Module.voidJobs = new Map());
	const job = Module.voidJobNext = (Module.voidJobNext || 0) + 1;
	const pool = Module.voidPools.get(UTF8ToString(Number(program)));
	const named = UTF8ToString(Number(codecs)).split('\n').slice(0, -1);
	jobs.set(job, { pool, state: 0, why: "", codecs: named, asked: [], parts: [], numbers: null, bytes: null, at: 0 });
	return job;
});
int32_t voidJob(const char *program, const char *files, const char *codecs) {
	voidPoolOpen(program, files);
	return jsVoidJob(program, codecs);
}

EM_JS(void, jsVoidJobNumber, (int32_t job, double number), { Module.voidJobs.get(job).asked.push(number); });
void voidJobNumber(int32_t job, double number) { jsVoidJobNumber(job, number); }

EM_JS(void, jsVoidJobText, (int32_t job, const char *text), {
	Module.voidJobs.get(job).parts.push(new TextEncoder().encode(UTF8ToString(Number(text))).buffer);
});
void voidJobText(int32_t job, const char *text) { jsVoidJobText(job, text); }

EM_JS(void, jsVoidJobFile, (int32_t job, int32_t file), {
	Module.voidJobs.get(job).parts.push(Module.voidFiles.byId.get(file).bytes);
});
void voidJobFile(int32_t job, int32_t file) { jsVoidJobFile(job, file); }

EM_JS(void, jsVoidJobSend, (int32_t id), {
	const job = Module.voidJobs.get(id);
	const pool = job.pool;
	if (pool.off) {
		job.state = 3;
		return;
	}
	pool.waiting.push(job);
	pool.pump();
});
void voidJobSend(int32_t job) { jsVoidJobSend(job); }

EM_JS(int32_t, jsVoidJobState, (int32_t job), { return Module.voidJobs.get(job).state; });
int32_t voidJobState(int32_t job) { return jsVoidJobState(job); }

EM_JS(void, jsVoidJobWhy, (int32_t job, char *out, int32_t capacity), {
	stringToUTF8(Module.voidJobs.get(job).why, out, capacity);
});
const char *voidJobWhy(int32_t job) {
	static char why[1024];
	jsVoidJobWhy(job, why, (int32_t)sizeof why);
	return why;
}

EM_JS(int32_t, jsVoidJobCount, (int32_t job), { return Module.voidJobs.get(job).numbers.byteLength / 8; });
int32_t voidJobCount(int32_t job) { return jsVoidJobCount(job); }

EM_JS(void, jsVoidJobNumbers, (int32_t job, double *to), {
	HEAPU8.set(new Uint8Array(Module.voidJobs.get(job).numbers), Number(to));
});
void voidJobNumbers(int32_t job, double *to) { jsVoidJobNumbers(job, to); }

EM_JS(void, jsVoidJobTake, (int32_t id, uint8_t *to, int32_t size), {
	const job = Module.voidJobs.get(id);
	HEAPU8.set(new Uint8Array(job.bytes, job.at, size), Number(to));
	job.at += size;
});
void voidJobTake(int32_t job, uint8_t *to, int32_t size) { jsVoidJobTake(job, to, size); }

EM_JS(void, jsVoidJobDrop, (int32_t id), {
	const job = Module.voidJobs.get(id);
	const at = job.pool.waiting.indexOf(job);
	if (at >= 0) job.pool.waiting.splice(at, 1);
	Module.voidJobs.delete(id);
});
void voidJobDrop(int32_t job) { jsVoidJobDrop(job); }
