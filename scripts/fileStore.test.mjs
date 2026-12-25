// The files useHttpFiles keeps on disk natively (src/loader/http.ms), against a local server.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtempSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { before, test } from "node:test";
import { promisify } from "node:util";

const run = promisify(execFile);
const native = "out/test/fileStore.exe";
const DAY_S = 86400;
// 500, 1000 and 2000 ms (file.ms RETRY_DELAY_MS); Windows alone takes 2 s to refuse a closed port.
const RETRY_WAITS_MS = 3500;

before(async () => {
	await run(process.env.MSC ?? "msc", ["build", "tests/js/fileStore.ms", `--output=${native}`, "--cache-dir=out/test/fileStore"]);
});

// A server whose files are `<name>-<version>`, with an ETag of the version.
async function serving(use) {
	const state = { version: 1, fault: 0, unsized: false, asked: [] };
	const credentials = (request) => `${request.headers.authorization} ${request.headers["x-app"]}`;
	const elsewhere = createServer((request, response) => { response.end(credentials(request)); });
	await new Promise((listening) => elsewhere.listen(0, "127.0.0.1", listening));
	const server = createServer((request, response) => {
		const conditions = [request.headers["if-none-match"], request.headers["if-modified-since"]];
		state.asked.push([request.url.slice(1), ...conditions.filter(Boolean)].join(" "));
		if (state.fault) { response.statusCode = state.fault; response.end("fault"); return; }
		if (request.url === "/silent" && state.asked.length < 2) return;
		if (request.url === "/private") { response.end(credentials(request)); return; }
		const moved = { "/privateMoved": "/private", "/privateGone": `http://127.0.0.1:${elsewhere.address().port}/` }[request.url];
		if (moved) { response.statusCode = 302; response.setHeader("location", moved); response.end(); return; }
		const tag = `"v${state.version}"`;
		response.setHeader("etag", tag);
		response.setHeader("last-modified", "Tue, 22 Dec 2026 00:00:00 GMT");
		if (request.headers["if-none-match"] === tag) { response.statusCode = 304; response.end(); return; }
		if (state.unsized) { request.socket.end(`HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n${request.url.slice(1)}-${state.version}`); return; }
		response.end(`${request.url.slice(1)}-${state.version}`);
	});
	await new Promise((listening) => server.listen(0, "127.0.0.1", listening));
	const url = `http://127.0.0.1:${server.address().port}/`;
	const kept = mkdtempSync(join(tmpdir(), "void-store-"));
	const ask = async (words, maxBytes = 0) => {
		state.asked = [];
		const env = { ...process.env, VOID_FILES_URL: url, VOID_FILES_KEPT: kept, VOID_FILES_ASK: words, VOID_FILES_MAX: String(maxBytes) };
		return (await run(native, [], { env, timeout: 20000 })).stdout.trim().split("\n");
	};
	const close = () => new Promise((closed) => { server.close(closed); server.closeAllConnections(); });
	try {
		await use({ state, ask, kept, close });
	} finally {
		if (server.listening) await close();
		elsewhere.close();
		rmSync(kept, { recursive: true });
	}
}

const files = (kept) => readdirSync(kept).filter((name) => name.length === 64);

test("a kept file is read without asking, an evicted one is asked about and kept when it is current", async () => {
	await serving(async ({ state, ask }) => {
		assert.deepEqual(await ask("a"), ["a a-1"]);
		assert.deepEqual(await ask("a !a"), ["a a-1", "!a a-1"]);
		assert.deepEqual(state.asked, ['a "v1" Tue, 22 Dec 2026 00:00:00 GMT']);
		state.version = 2;
		assert.deepEqual(await ask("a !a a"), ["a a-1", "!a a-2", "a a-2"]);
		assert.deepEqual(await ask("!a"), ["!a a-2"]);
		assert.deepEqual(state.asked, ['a "v2" Tue, 22 Dec 2026 00:00:00 GMT']);
	});
});

test("a server at fault or gone leaves the kept copy, and a refusal is a refusal", async () => {
	await serving(async ({ state, ask, close }) => {
		await ask("a");
		state.fault = 503;
		assert.deepEqual(await ask("!a b"), ["!a a-1", "b failed: HTTP 503"]);
		state.fault = 404;
		assert.deepEqual(await ask("!a"), ["!a failed: HTTP 404"]);
		await close();
		const started = Date.now();
		assert.deepEqual(await ask("a !a"), ["a a-1", "!a a-1"]);
		assert.ok(Date.now() - started < RETRY_WAITS_MS, "the kept copy waited for the retries");
	});
});

test("past maxBytes the longest unused files leave until half is left", async () => {
	await serving(async ({ state, ask, kept }) => {
		const names = Array.from("abcdefghij");
		await ask(names.join(" "));
		const past = Date.now() / 1000 - 1000;
		for (const name of readdirSync(kept)) utimesSync(join(kept, name), past, past);
		await ask("a");
		const partial = join(kept, "left.part");
		writeFileSync(partial, "half");
		utimesSync(partial, past - 2 * DAY_S, past - 2 * DAY_S);
		await ask("k", 30);
		const total = files(kept).reduce((sum, name) => sum + statSync(join(kept, name)).size, 0);
		assert.ok(total <= 15, `${total} bytes are left`);
		assert.deepEqual(readdirSync(kept).filter((name) => name.endsWith(".part")), []);
		assert.equal(readdirSync(kept).length, 2 * files(kept).length);
		await ask("a k");
		assert.deepEqual(state.asked, []);
	});
});

test("clearHttpFiles removes the kept files and nothing else", async () => {
	await serving(async ({ state, ask, kept }) => {
		writeFileSync(join(kept, "mine.txt"), "mine");
		assert.deepEqual(await ask("a b clear a"), ["a a-1", "b b-1", "a a-1"]);
		assert.deepEqual(state.asked, ["a", "b", "a"]);
		assert.equal(files(kept).length, 1);
		assert.ok(readdirSync(kept).includes("mine.txt"));
	});
});

test("prefetched files all arrive though nobody reads them, and a dropped load is not sent", async () => {
	await serving(async ({ state, ask }) => {
		assert.deepEqual(await ask("prefetch"), ["prefetch waited"]);
		assert.equal(state.asked.filter((name) => name.startsWith("held")).length, 20);
		const dropped = state.asked.filter((name) => name.startsWith("dropped")).length;
		assert.ok(dropped <= 6, `${dropped} dropped loads were sent`);
	});
});

test("a request carries the app's headers through a redirect, its credentials only within the origin; a silent server is asked again", async () => {
	await serving(async ({ state, ask }) => {
		assert.deepEqual(await ask("silent private privateMoved privateGone"), [
			"silent silent-1", "private Bearer token void", "privateMoved Bearer token void", "privateGone undefined void",
		]);
		assert.deepEqual(state.asked, ["silent", "silent", "private", "privateMoved", "private", "privateGone"]);
	});
});

test("a body that ends with its connection is loaded and not kept", async () => {
	await serving(async ({ state, ask, kept }) => {
		state.unsized = true;
		assert.deepEqual(await ask("a"), ["a a-1"]);
		assert.deepEqual(readdirSync(kept), []);
	});
});

test("finishLoad answers on the spot, runs no timer of the app, and keeps the file as any load does", async () => {
	await serving(async ({ state, ask, kept }) => {
		assert.deepEqual(await ask("=a a"), ["=a a-1 timers 0", "a a-1"]);
		assert.equal(files(kept).length, 1);
		state.fault = 404;
		assert.deepEqual(await ask("=b"), ["=b failed: HTTP 404 timers 0"]);
	});
});
