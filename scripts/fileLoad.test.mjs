// src/loader on --target=js and, with http.ms, natively, against a local server that counts requests.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { before, test } from "node:test";
import { promisify } from "node:util";
import { constants, createGzip } from "node:zlib";
import { randomBytes } from "node:crypto";

const run = promisify(execFile);
const png = readFileSync("tests/fixtures/png/alpha2x2.png");
const script = "out/test/fileLoad.js";
const native = "out/test/fileLoad.exe";
const cache = "--cache-dir=out/test/fileLoad";
const half = Buffer.concat(Array(50).fill(randomBytes(1000)));
let packed = [];

// Two halves, each readable on its own, as a server that compresses while it sends.
async function gzipHalves() {
	const gzip = createGzip();
	const parts = [[]];
	gzip.on("data", (part) => parts.at(-1).push(part));
	gzip.write(half);
	await new Promise((flushed) => gzip.flush(constants.Z_SYNC_FLUSH, flushed));
	parts.push([]);
	await new Promise((ended) => { gzip.on("end", ended); gzip.end(half); });
	return parts.map((part) => Buffer.concat(part));
}

// What a page sees of a file from another origin: the length of the compressed body, and not that it
// is compressed. Node shows every header, so it is taken away.
const crossOrigin = "data:text/javascript," + encodeURIComponent(
	`const get = Headers.prototype.get; Headers.prototype.get = function (name) { return name === "content-encoding" ? null : get.call(this, name); };`);

before(async () => {
	packed = await gzipHalves();
	const msc = process.env.MSC ?? "msc";
	await run(msc, ["build", "--target=js", "tests/js/fileLoad.ms", `--output=${script}`, cache]);
	await run(msc, ["build", "tests/js/fileLoad.ms", `--output=${native}`, cache]);
});

// What the program printed, and what the server saw of it.
async function load(command, kept = "", port = 0) {
	const asked = new Map();
	const revalidated = [];
	let open = 0;
	let most = 0;
	const server = createServer((request, response) => {
		if (request.url.startsWith("/held")) { setTimeout(() => response.end(png), 600); return; }
		asked.set(request.url, (asked.get(request.url) ?? 0) + 1);
		if (request.headers["cache-control"]) revalidated.push(request.url);
		if (request.url === "/cut" && asked.get("/cut") < 3) { request.socket.destroy(); return; }
		if (request.url === "/slow") {
			response.setHeader("content-length", 4000);
			response.write(Buffer.alloc(1000));
			setTimeout(() => response.end(Buffer.alloc(3000)), 100);
			return;
		}
		if (request.url === "/packed" || request.url === "/measured") {
			const parts = request.headers["accept-encoding"]?.includes("gzip") ? packed : [half, half];
			if (parts === packed) response.setHeader("content-encoding", "gzip");
			if (request.url === "/measured") response.setHeader("x-file-size", 2 * half.length);
			response.setHeader("content-length", parts[0].length + parts[1].length);
			response.write(parts[0]);
			setTimeout(() => response.end(parts[1]), 100);
			return;
		}
		most = Math.max(most, ++open);
		setTimeout(() => {
			open--;
			if (request.url === "/missing") response.statusCode = 404;
			response.end(request.url === "/missing" ? "" : png);
		}, 20);
	});
	await new Promise((listening) => server.listen(port, "127.0.0.1", listening));
	try {
		const listened = server.address().port;
		const env = { ...process.env, VOID_FILES_URL: `http://127.0.0.1:${listened}/`, VOID_FILES_KEPT: kept };
		const { stdout } = await run(command[0], command.slice(1), { env, timeout: 20000 });
		return { lines: stdout.trim().split("\n"), asked, revalidated, most, port: listened };
	} finally {
		server.close();
	}
}

// macOS has no such mask, so there the program has every core.
function onFourCores(program) {
	if (process.platform === "linux") return ["taskset", "-c", "0-3", program];
	if (process.platform === "win32") return ["cmd", "/c", "start", "/b", "/wait", "/affinity", "f", program.replaceAll("/", "\\")];
	return [program];
}

function linesOf(partly, native) {
	return [
		`same=true bytes=${png.length} heard=1 missing=HTTP 404 prefetched=9`,
		`cut=${png.length} slow=4000 partly=${partly} inside=${png.length} group=1 `,
		`packed=${2 * half.length} early=false measured=${2 * half.length} known=${partly ? 0.5 : 0}`,
		`fresh=true ${png.length}`,
		...(native ? ["beside=true"] : []),
	];
}

function assertLoaded(seen, native) {
	assert.deepEqual(seen.lines, linesOf(true, native));
	assert.equal(seen.asked.get("/cut"), 3);
	assert.equal(seen.asked.get("/missing"), 1);
	assert.equal(seen.asked.get("/a.png"), 2);
	assert.equal(seen.asked.get("/a.png?dropped"), undefined);
}

test("in JS a URL is fetched once, prefetches six at a time, a cut connection again, an evicted file revalidated", async () => {
	const seen = await load(["node", "--import", crossOrigin, script]);
	assertLoaded(seen, false);
	assert.ok(seen.most <= 6 + 1, `${seen.most} requests at once`);
	assert.deepEqual(seen.revalidated, ["/a.png"]);
});

test("a native program loads the same files the same way off its own thread", async () => {
	// On four cores six requests would hold every thread that reads files.
	const seen = await load(onFourCores(native));
	assertLoaded(seen, true);
	assert.ok(seen.most <= 6 + 2, `${seen.most} requests at once`);
});

test("files kept on disk are read back by the next run, an evicted one and a refused one asked for again", async () => {
	const kept = mkdtempSync(join(tmpdir(), "void-files-"));
	try {
		const first = await load([native], kept);
		assertLoaded(first, true);
		assert.deepEqual(readdirSync(kept).filter((name) => name.endsWith(".part")), []);
		const second = await load([native], kept, first.port);
		// A file read from disk has no part to tell.
		assert.deepEqual(second.lines, linesOf(false, true));
		// Files on disk free a slot at once, so the dropped prefetch may have been sent by then.
		second.asked.delete("/a.png?dropped");
		assert.deepEqual([...second.asked].sort(), [["/a.png", 1], ["/missing", 1]]);
	} finally {
		rmSync(kept, { recursive: true });
	}
});
