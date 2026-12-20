// src/loader on --target=js and, with http.ms, natively, against a local server that counts requests.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { before, test } from "node:test";
import { promisify } from "node:util";

const run = promisify(execFile);
const png = readFileSync("tests/fixtures/png/alpha2x2.png");
const script = "out/test/fileLoad.js";
const native = "out/test/fileLoad.exe";

before(async () => {
	const msc = process.env.MSC ?? "msc";
	await run(msc, ["build", "--target=js", "tests/js/fileLoad.ms", `--output=${script}`]);
	await run(msc, ["build", "tests/js/fileLoad.ms", `--output=${native}`]);
});

// What the program printed, and what the server saw of it.
async function load(command, kept = "", port = 0) {
	const asked = new Map();
	const revalidated = [];
	let open = 0;
	let most = 0;
	const server = createServer((request, response) => {
		asked.set(request.url, (asked.get(request.url) ?? 0) + 1);
		if (request.headers["cache-control"]) revalidated.push(request.url);
		if (request.url === "/cut" && asked.get("/cut") < 3) { request.socket.destroy(); return; }
		if (request.url === "/slow") {
			response.setHeader("content-length", 4000);
			response.write(Buffer.alloc(1000));
			setTimeout(() => response.end(Buffer.alloc(3000)), 100);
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

function assertLoaded(seen, partly) {
	assert.deepEqual(seen.lines, [
		`same=true bytes=${png.length} heard=1 missing=HTTP 404 prefetched=9`,
		`cut=${png.length} slow=4000 partly=${partly} inside=${png.length} group=1 `,
		`fresh=true ${png.length}`,
	]);
	assert.equal(seen.asked.get("/cut"), 3);
	assert.equal(seen.asked.get("/missing"), 1);
	assert.equal(seen.asked.get("/a.png"), 2);
	assert.equal(seen.asked.get("/a.png?dropped"), undefined);
}

test("in JS a URL is fetched once, prefetches six at a time, a cut connection again, an evicted file revalidated", async () => {
	const seen = await load(["node", script]);
	assertLoaded(seen, true);
	assert.ok(seen.most <= 6 + 1, `${seen.most} requests at once`);
	assert.deepEqual(seen.revalidated, ["/a.png"]);
});

test("a native program loads the same files the same way off its own thread", async () => {
	const seen = await load([native]);
	assertLoaded(seen, false);
	assert.ok(seen.most <= 6 + 2, `${seen.most} requests at once`);
});

test("files kept on disk are read back by the next run, an evicted one and a refused one asked for again", async () => {
	const kept = mkdtempSync(join(tmpdir(), "void-files-"));
	try {
		const first = await load([native], kept);
		assertLoaded(first, false);
		assert.deepEqual(readdirSync(kept).filter((name) => name.endsWith(".part")), []);
		const second = await load([native], kept, first.port);
		assert.deepEqual(second.lines, first.lines);
		// Files on disk free a slot at once, so the dropped prefetch may have been sent by then.
		second.asked.delete("/a.png?dropped");
		assert.deepEqual([...second.asked].sort(), [["/a.png", 1], ["/missing", 1]]);
	} finally {
		rmSync(kept, { recursive: true });
	}
});
