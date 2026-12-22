// The files useHttpFiles keeps in a browser (fileLoad.c voidFilesStore, pageStore.jms), in headless
// Chrome: tests/js/fileStore.ms built for both web targets and run anew for each visit.
import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { promisify } from "node:util";
import { chromePath } from "./chromePath.mjs";

const run = promisify(execFile);
const msc = process.env.MSC ?? "msc";
const debugPort = Number(process.env.VOID_CDP_PORT || 9347);
const builds = { "emcc": "out/test/pageStore/fileStore.js", "--target=js": "out/test/fileStoreJs.js" };
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let browser = null;
let profile = "";

before(async () => {
	await Promise.all([
		run("bash", ["-c", `. "\${EMSDK_DIR:-$HOME/projects/emsdk}/emsdk_env.sh" >/dev/null 2>&1; mkdir -p out/test/pageStore; ${msc} build tests/js/fileStore.ms --os=emcc --output=${builds.emcc}`], { maxBuffer: 1 << 26 }),
		run(msc, ["build", "--target=js", "tests/js/fileStore.ms", `--output=${builds["--target=js"]}`], { maxBuffer: 1 << 26 }),
	]);
	profile = mkdtempSync(join(tmpdir(), "void-page-store-"));
	browser = spawn(chromePath(), ["--headless=new", `--remote-debugging-port=${debugPort}`, `--user-data-dir=${profile}`, "--no-first-run", "about:blank"], { stdio: "ignore" });
	for (let i = 0; i < 100; i++) {
		try { if ((await fetch(`http://127.0.0.1:${debugPort}/json/version`)).ok) return; } catch {}
		await sleep(100);
	}
	throw new Error("Chrome did not open its DevTools port");
});

after(async () => {
	if (browser) { const gone = new Promise((exited) => browser.once("exit", exited)); browser.kill(); await gone; }
	if (profile) rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
});

// A page of its own origin, and a second server for the files, so a file may be asked for by a full
// URL and beside the page, and the file server may go away while the page can still open.
async function serving(build, use) {
	const state = { version: 1, fault: 0, gone: false, asked: [], quota: 0 };
	const files = (request, response) => {
		const name = request.url.slice(1);
		state.asked.push(name);
		if (state.gone) { request.socket.destroy(); return; }
		response.setHeader("access-control-allow-origin", "*");
		response.setHeader("cache-control", "no-store");
		response.setHeader("vary", "*");
		if (name.startsWith("private")) {
			response.setHeader("access-control-allow-origin", request.headers.origin ?? "*");
			response.setHeader("access-control-allow-credentials", "true");
			response.setHeader("access-control-allow-headers", "authorization, x-app");
			if (request.method === "OPTIONS") { response.end(); return; }
			const { authorization, cookie, "x-app": app } = request.headers;
			response.setHeader("set-cookie", `seen=${name}`);
			response.end(`${authorization} ${app} ${cookie}`);
			return;
		}
		if (/^(silent|stalled)/.test(name) && state.asked.filter((asked) => asked === name).length < 2) {
			if (name.startsWith("stalled")) response.write("half");
			return;
		}
		if (state.fault) { response.statusCode = state.fault; response.end("fault"); return; }
		response.end(name.startsWith("big") ? Buffer.alloc(8 << 20, "x") : `${name}-${state.version}`);
	};
	const script = builds[build];
	const page = createServer((request, response) => {
		const path = request.url.split("?")[0];
		if (path === "/page") {
			const env = JSON.stringify(state.env);
			response.setHeader("content-type", "text/html");
			response.end(`<script>var process = { env: ${env} }; var Module = { preRun: [() => Object.assign(ENV, ${env})] };</script><script src="/fileStore.js"></script>`);
		} else if (path === "/fileStore.js") {
			response.end(readFileSync(script));
		} else if (path === "/fileStore.wasm") {
			response.setHeader("content-type", "application/wasm");
			response.end(readFileSync(script.replace(/js$/, "wasm")));
		} else if (path === "/favicon.ico") {
			response.statusCode = 204;
			response.end();
		} else {
			files(request, response);
		}
	});
	const other = createServer(files);
	for (const server of [page, other]) await new Promise((listening) => server.listen(0, "127.0.0.1", listening));
	const origin = `http://127.0.0.1:${page.address().port}`;
	const far = `http://127.0.0.1:${other.address().port}/`;
	const visit = async (words, { maxBytes = 0, beside = false } = {}) => {
		state.asked = [];
		state.env = { VOID_FILES_URL: beside ? "" : far, VOID_FILES_KEPT: "store", VOID_FILES_ASK: words, VOID_FILES_MAX: String(maxBytes) };
		const tab = await (await fetch(`http://127.0.0.1:${debugPort}/json/new?about:blank`, { method: "PUT" })).json();
		const socket = new WebSocket(tab.webSocketDebuggerUrl);
		await new Promise((opened) => { socket.onopen = opened; });
		const lines = [];
		let id = 0;
		const answers = new Map();
		socket.onmessage = ({ data }) => {
			const message = JSON.parse(data);
			if (message.id) answers.get(message.id)?.(message);
			if (message.method === "Runtime.consoleAPICalled") lines.push(message.params.args.map((arg) => arg.value).join(" "));
			if (message.method === "Runtime.exceptionThrown") lines.push(`EXCEPTION ${message.params.exceptionDetails.exception?.description}`);
		};
		const send = (method, params = {}) => new Promise((answer) => { answers.set(++id, answer); socket.send(JSON.stringify({ id, method, params })); });
		await send("Runtime.enable");
		if (state.quota) await send("Storage.overrideQuotaForOrigin", { origin, quotaSize: state.quota });
		await send("Page.navigate", { url: `${origin}/page` });
		const wanted = words.split(" ").filter((word) => word !== "clear").length;
		const said = () => lines.filter((line) => !line.startsWith("useHttpFiles"));
		for (let waited = 0; said().length < wanted && waited < 15000; waited += 20) await sleep(20);
		await sleep(150);
		socket.close();
		await fetch(`http://127.0.0.1:${debugPort}/json/close/${tab.id}`);
		return { said: said(), warned: lines.filter((line) => line.startsWith("useHttpFiles")) };
	};
	try {
		await use({ state, visit });
	} finally {
		for (const server of [page, other]) { server.closeAllConnections(); server.close(); }
	}
}

for (const build of Object.keys(builds)) {
	test(`${build}: a full URL is asked for once over two visits, an evicted one again`, async () => {
		await serving(build, async ({ state, visit }) => {
			assert.deepEqual((await visit("a")).said, ["a a-1"]);
			state.version = 2;
			assert.deepEqual((await visit("a !a a")).said, ["a a-1", "!a a-2", "a a-2"]);
			assert.deepEqual(state.asked, ["a"]);
		});
	});

	test(`${build}: a request carries the headers and cookies the app gives it`, async () => {
		await serving(build, async ({ visit }) => {
			const { said } = await visit("private1 private2");
			assert.match(said[0], /^private1 Bearer token void /);
			assert.equal(said[1], "private2 Bearer token void seen=private1");
		});
	});

	test(`${build}: a server that sends nothing for the timeout, at first or midway, is asked again`, async () => {
		await serving(build, async ({ state, visit }) => {
			assert.deepEqual((await visit("silent stalled")).said, ["silent silent-1", "stalled stalled-1"]);
			assert.deepEqual(state.asked, ["silent", "silent", "stalled", "stalled"]);
		});
	});

	test(`${build}: a file beside the page is asked for each visit and kept for when nobody answers`, async () => {
		await serving(build, async ({ state, visit }) => {
			await visit("a", { beside: true });
			state.version = 2;
			assert.deepEqual((await visit("a", { beside: true })).said, ["a a-2"]);
			state.fault = 503;
			assert.deepEqual((await visit("a", { beside: true })).said, ["a a-2"]);
			state.fault = 404;
			assert.deepEqual((await visit("a", { beside: true })).said, ["a failed: HTTP 404"]);
			state.fault = 0;
			state.gone = true;
			assert.deepEqual((await visit("a !a", { beside: true })).said, ["a a-2", "!a a-2"]);
		});
	});

	test(`${build}: past maxBytes the longest unused leave until half is left`, async () => {
		await serving(build, async ({ state, visit }) => {
			await visit("a b c d e f g h i j");
			await visit("a");
			await visit("k", { maxBytes: 30 });
			assert.deepEqual((await visit("a k j")).said, ["a a-1", "k k-1", "j j-1"]);
			assert.deepEqual(state.asked, []);
			await visit("b c d e f g h i");
			// 33 bytes were kept; the six longest unused left, and 15 stayed.
			assert.deepEqual(state.asked, ["b", "c", "d", "e", "f", "g"]);
		});
	});

	test(`${build}: a full disk still loads the file, says so once, and clearing empties the store`, async () => {
		await serving(build, async ({ state, visit }) => {
			state.quota = 20 << 20;
			const full = await visit("big1 big2 big3 big4");
			assert.deepEqual(full.said.map((line) => line.length), Array(4).fill((8 << 20) + 5));
			assert.equal(full.warned.length, 1, full.warned.join("; "));
			state.quota = 0;
			assert.deepEqual((await visit("a clear a")).said, ["a a-1", "a a-1"]);
			assert.deepEqual(state.asked, ["a", "a"]);
		});
	});
}
