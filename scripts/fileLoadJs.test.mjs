// src/loader/file.ms on --target=js, against a local server that counts requests.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { test } from "node:test";
import { promisify } from "node:util";

const run = promisify(execFile);
const png = readFileSync("tests/fixtures/png/alpha2x2.png");
const program = "out/test/fileLoad.js";

test("the loader fetches a URL once, six prefetches at a time, retries a cut connection and revalidates an evicted file", async () => {
	await run(process.env.MSC ?? "msc", ["build", "--target=js", "tests/js/fileLoad.ms", `--output=${program}`]);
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
	await new Promise((listening) => server.listen(0, "127.0.0.1", listening));
	try {
		const env = { ...process.env, VOID_FILES_URL: `http://127.0.0.1:${server.address().port}/` };
		const { stdout } = await run("node", [program], { env, timeout: 10000 });
		assert.deepEqual(stdout.trim().split("\n"), [
			`same=true bytes=${png.length} heard=1 missing=HTTP 404 prefetched=9`,
			`cut=${png.length} slow=4000 partly=true inside=${png.length} group=1 `,
			`fresh=true ${png.length}`,
		]);
		assert.equal(asked.get("/cut"), 3);
		assert.equal(asked.get("/missing"), 1);
		assert.equal(asked.get("/a.png"), 2);
		assert.deepEqual(revalidated, ["/a.png"]);
		assert.equal(asked.get("/a.png?dropped"), undefined);
		assert.ok(most <= 6, `${most} requests at once`);
	} finally {
		server.close();
	}
});
