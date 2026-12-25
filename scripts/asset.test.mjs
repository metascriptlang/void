// asset() of src/loader and its packaging step, on tests/fixtures/assetApp: a file of the app, one of
// a library, and one only dead code names. Native and web releases are built through the fixture's
// build.ms from a fresh copy, so the build store has never seen their bytes.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { after, test } from "node:test";
import { promisify } from "node:util";

const run = promisify(execFile);
const msc = process.env.MSC ?? "msc";
const emsdk = process.env.EMSDK ?? join(homedir(), "projects/emsdk");
const card = resolve("tests/fixtures/assetApp/art/card.png");
const note = resolve("tests/fixtures/assetLib/files/note.txt");
const id = `assetRun${process.pid}`;
// out/<id> stands where tests/fixtures stands, so the fixtures' relative imports still reach src/.
const copy = resolve("out", id);
const app = join(copy, "assetApp");

mkdirSync(copy, { recursive: true });
cpSync("tests/fixtures/assetApp", app, { recursive: true, filter: (from) => !from.endsWith("/out") });
cpSync("tests/fixtures/assetLib", join(copy, "assetLib"), { recursive: true });
writeFileSync(join(app, "src/main.ms"), `${readFileSync(join(app, "src/main.ms"), "utf8")}console.log("${id}");\n`);
after(() => rmSync(copy, { recursive: true, force: true }));

function lines(text) { return text.trim().split("\n"); }

function hashed(file) { return createHash("sha256").update(readFileSync(file)).digest("hex").slice(0, 16); }

for (const mode of [[], ["--release"]]) {
	test(`a native program nobody packaged reads each file where it lies ${mode}`, async () => {
		const { stdout } = await run(msc, ["run", "--no-color", ...mode, "tests/fixtures/assetApp/src/main.ms"]);
		assert.deepEqual(lines(stdout).slice(-2), [card, note]);
	});
}

test("a packaged native release reads the default font beside it, and only there", async () => {
	await run(msc, ["build", "--no-color", "text"], { cwd: app });
	const program = join(app, "out/text/text");
	const [font] = readdirSync(join(app, "out/text/assets"));
	assert.match(font, /^font\.[0-9a-f]{16}\.ttf$/);
	assert.match((await run(program, [], { cwd: tmpdir() })).stdout, /default face \d/);
	rmSync(join(app, "out/text/assets", font));
	assert.match((await run(program, [], { cwd: tmpdir() })).stdout, /font\.[0-9a-f]{16}\.ttf did not load[^]*default face -2/);
});

test("a path to no file stops the build at the call", async () => {
	writeFileSync(join(app, "src/missing.ms"), 'import { asset } from "../../../../src/loader/asset";\nconsole.log(asset("./nope.png"));\n');
	await assert.rejects(run(msc, ["check", "--no-color", join(app, "src/missing.ms")]), (error) => {
		assert.match(error.stdout + error.stderr, /asset: there is no file .*nope\.png/);
		return true;
	});
});

test("a native release ships the files its live code names, beside the program", async () => {
	await run(msc, ["build", "--no-color", "native"], { cwd: app });
	const shipped = readdirSync(join(app, "out/native/assets")).sort();
	assert.equal(shipped.length, 2);
	assert.match(shipped[0], /^card\.[0-9a-f]{16}\.png$/);
	assert.match(shipped[1], /^note\.[0-9a-f]{16}\.txt$/);
	const { stdout } = await run(join(app, "out/native/app"), [], { cwd: tmpdir() });
	const [cardPath, notePath, last] = lines(stdout);
	assert.equal(last, id);
	assert.deepEqual(readFileSync(cardPath), readFileSync(card));
	assert.deepEqual(readFileSync(notePath), readFileSync(note));
});

test("inside a macOS app bundle the program reads its files from Resources", { skip: process.platform !== "darwin" && "macOS only" }, async () => {
	const built = join(app, "out/native");
	if (!existsSync(join(built, "app"))) { await run(msc, ["build", "--no-color", "native"], { cwd: app }); }
	const contents = join(copy, "Bundled.app/Contents");
	mkdirSync(join(contents, "MacOS"), { recursive: true });
	cpSync(join(built, "app"), join(contents, "MacOS/app"));
	cpSync(join(built, "assets"), join(contents, "Resources/assets"), { recursive: true });
	const { stdout } = await run(join(contents, "MacOS/app"), [], { cwd: tmpdir() });
	const [cardPath, notePath] = lines(stdout);
	assert.ok(cardPath.startsWith(join(contents, "Resources/assets/")), cardPath);
	assert.deepEqual(readFileSync(cardPath), readFileSync(card));
	assert.deepEqual(readFileSync(notePath), readFileSync(note));
});

async function namesByContent(step) {
	const site = join(app, "out", step);
	const want = [`assets/card.${hashed(card)}.png`, `assets/note.${hashed(note)}.txt`];
	assert.deepEqual(readdirSync(join(site, "assets")).map((name) => `assets/${name}`).sort(), want);
	const { stdout } = await run("node", [join(site, "app.js")]);
	assert.deepEqual(lines(stdout), [...want, id]);
}

test("a web release names each file by the hash of its content", { skip: !existsSync(join(emsdk, "emsdk_env.sh")) && "no emsdk" }, async () => {
	await run("bash", ["-c", `. "${emsdk}/emsdk_env.sh" >/dev/null 2>&1 && "${msc}" build --no-color web`], { cwd: app });
	await namesByContent("web");
});

test("a JavaScript release does too", async () => {
	await run(msc, ["build", "--no-color", "js"], { cwd: app });
	await namesByContent("js");
});

test("a web release builds the program a page names for a Worker, with the defines the page asks for", { skip: !existsSync(join(emsdk, "emsdk_env.sh")) && "no emsdk" }, async () => {
	await run("bash", ["-c", `. "${emsdk}/emsdk_env.sh" >/dev/null 2>&1 && "${msc}" build --no-color page`], { cwd: app });
	const site = join(app, "out/page");
	const shipped = readdirSync(join(site, "assets"));
	assert.equal(shipped.length, 1);
	const worker = join(site, "assets", shipped[0]);
	assert.equal(shipped[0], `counted.${hashed(worker)}.js`);
	assert.equal(lines((await run("node", [join(site, "page.js")])).stdout)[0], `assets/${shipped[0]}`);
	const { stdout } = await run("node", ["-e", `globalThis.addEventListener = () => {}; require(${JSON.stringify(worker)})`]);
	assert.deepEqual(lines(stdout), ["counted twice"]);
});
