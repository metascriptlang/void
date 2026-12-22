import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { crc32, deflateSync } from 'node:zlib';
import { chromePath } from './chromePath.mjs';

//   node scripts/webGolden.mjs <runner url> <captured set> [scene prefix ...]
//   node scripts/webGolden.mjs --self-check
// The scene list comes from the runner page itself (VOID_SCENE_LIST), so it is the table of the
// binary that captures. A prefix keeps only the rows whose name starts with it (scripts/golden.sh's filter).

// A scene is one page load and one frame: on m1m (2026-12-08) the median took 103 ms and the slowest
// 258 ms of 125 x 2, so 10 s is a stuck page; the TIMES line each run prints shows the margin.
const sceneTimeoutMs = 10000;
const exceptionGraceMs = 1000;
const abortAfterAlike = 3;
const logTailLines = 20;

// What one scene's wait has come to: 'wait', 'done', 'threw' or 'timeout'.
export function waitVerdict(done, waitedMs, exceptionAtMs) {
	if (done !== null) return 'done';
	if (exceptionAtMs !== null && waitedMs - exceptionAtMs >= exceptionGraceMs) return 'threw';
	if (waitedMs >= sceneTimeoutMs) return 'timeout';
	return 'wait';
}

// The key two failed scenes share when they failed the same way, or null for a scene whose own
// verdict decided (captured, or the runner's FAIL and exit code).
export function alikeKey(outcome) {
	if (outcome.verdict === 'timeout') return 'timed out';
	if (outcome.verdict === 'threw') return `threw ${outcome.exception.split('\n')[0]}`;
	return null;
}

export function shouldAbort(outcomes) {
	if (outcomes.length < abortAfterAlike) return false;
	const last = outcomes.slice(-abortAfterAlike).map(alikeKey);
	return last[0] !== null && last.every((k) => k === last[0]);
}

// The rows of the runner's VOID_SCENE_LIST output (name, phase, width, height, dpi, steps).
export function parseList(lines) {
	return lines.map((line) => line.split('\t')).filter((f) => f.length >= 4 && f[0].includes('/'))
		.map(([name, , w, h], index) => ({ index, name, w: Number(w), h: Number(h) }));
}

export function selectScenes(scenes, prefixes) {
	return prefixes.length === 0 ? scenes : scenes.filter((s) => prefixes.some((p) => s.name.startsWith(p)));
}

function selfCheck() {
	let bad = 0;
	const check = (label, got, want) => {
		const ok = JSON.stringify(got) === JSON.stringify(want);
		console.log(`${ok ? 'PASS' : 'FAIL'}  web: ${label}${ok ? '' : ` — expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`}`);
		if (!ok) bad++;
	};
	const threw = (exception) => ({ verdict: 'threw', exception });
	const crash = 'RuntimeError: null function or function signature mismatch\n    at runner.wasm';
	check('a runner that throws at init stops the run after three scenes',
		[1, 2, 3].map((n) => shouldAbort(Array(n).fill(threw(crash)))), [false, false, true]);
	check('three timeouts in a row stop the run', shouldAbort(Array(3).fill({ verdict: 'timeout' })), true);
	check('a capture between two throws keeps the run going',
		shouldAbort([threw(crash), { verdict: 'done' }, threw(crash)]), false);
	check('three different exceptions keep the run going',
		shouldAbort([threw('RuntimeError: a'), threw('RuntimeError: b'), threw('RuntimeError: c')]), false);
	check('a throw then two timeouts keep the run going',
		shouldAbort([threw(crash), { verdict: 'timeout' }, { verdict: 'timeout' }]), false);
	check('three scenes the runner itself failed keep the run going', shouldAbort(Array(3).fill({ verdict: 'done' })), false);
	check('an exception with no voidDone ends the wait after the grace',
		[waitVerdict(null, 500, 0), waitVerdict(null, exceptionGraceMs, 0)], ['wait', 'threw']);
	check('an exception after voidDone is the runner exiting, not a crash', waitVerdict(0, 5000, 0), 'done');
	check('a page that never answers times out at the limit',
		[waitVerdict(null, sceneTimeoutMs - 100, null), waitVerdict(null, sceneTimeoutMs, null)], ['wait', 'timeout']);
	const list = parseList(['prim/rect\tP0\t256\t256\t1\t0', 'emscripten noise', 'text/a\tP3\t64\t32\t1\t0', 'prim/line\tP0\t8\t8\t1\t0']);
	check('the list keeps the runner rows in table order', list.map((s) => `${s.index} ${s.name} ${s.w}x${s.h}`),
		['0 prim/rect 256x256', '1 text/a 64x32', '2 prim/line 8x8']);
	check('a prefix keeps its rows and their table index', selectScenes(list, ['prim/']).map((s) => s.index), [0, 2]);
	check('two prefixes keep both', selectScenes(list, ['text/', 'prim/l']).map((s) => s.name), ['text/a', 'prim/line']);
	check('a filter is a prefix, not a substring', selectScenes(list, ['rect']), []);
	check('a prefix that names no row selects nothing', selectScenes(list, ['zzz/']), []);
	check('no prefix keeps every row', selectScenes(list, []).length, 3);
	return bad === 0 ? 0 : 1;
}

if (process.argv[2] === '--self-check') process.exit(selfCheck());

const [runnerUrl, backend, ...prefixes] = process.argv.slice(2);
const chrome = chromePath();
const port = Number(process.env.VOID_CDP_PORT || 9337);

const profile = mkdtempSync(join(tmpdir(), 'void-cdp-'));
const browser = spawn(chrome, [
	'--headless=new', '--enable-unsafe-webgpu', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
	'--password-store=basic', '--force-device-scale-factor=1', '--window-size=1024,768', '--no-first-run', 'about:blank',
], { stdio: 'ignore' });

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function waitForBrowser() {
	for (let i = 0; i < 100; i++) {
		try {
			const r = await fetch(`http://127.0.0.1:${port}/json/version`);
			if (r.ok) return;
		} catch {}
		await sleep(100);
	}
	throw new Error('Chrome did not open its DevTools port');
}

function session(url) {
	const ws = new WebSocket(url);
	let next = 1;
	const pending = new Map();
	const logs = [];
	ws.onmessage = (event) => {
		const msg = JSON.parse(event.data);
		if (msg.id && pending.has(msg.id)) {
			pending.get(msg.id)(msg);
			pending.delete(msg.id);
		} else if (msg.method === 'Runtime.consoleAPICalled') {
			logs.push(msg.params.args.map((a) => a.value ?? '').join(' '));
		} else if (msg.method === 'Runtime.exceptionThrown') {
			const d = msg.params.exceptionDetails;
			logs.push(`EXCEPTION ${d.exception?.description ?? d.text}`);
		}
	};
	const send = (method, params = {}) => new Promise((resolve) => {
		const id = next++;
		pending.set(id, resolve);
		ws.send(JSON.stringify({ id, method, params }));
	});
	const open = new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; });
	return { open, send, logs, close: () => ws.close() };
}

// The PNG capture.c writes (8-bit RGB, alpha dropped) from the RGBA a --target=js runner hands over.
function encodePng(width, height, rgba) {
	const stride = width * 3 + 1;
	const rows = Buffer.alloc(stride * height);
	for (let i = 0; i < width * height; i++) {
		const at = Math.floor(i / width) * stride + 1 + (i % width) * 3;
		rows[at] = rgba[i * 4];
		rows[at + 1] = rgba[i * 4 + 1];
		rows[at + 2] = rgba[i * 4 + 2];
	}
	const chunk = (name, data) => {
		const body = Buffer.concat([Buffer.from(name, 'latin1'), data]);
		const out = Buffer.alloc(body.length + 8);
		out.writeUInt32BE(data.length, 0);
		body.copy(out, 4);
		out.writeUInt32BE(crc32(body), body.length + 4);
		return out;
	};
	const header = Buffer.alloc(13);
	header.writeUInt32BE(width, 0);
	header.writeUInt32BE(height, 4);
	header[8] = 8;
	header[9] = 2;
	return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', header),
		chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0))]);
}

async function evaluate(s, expression) {
	const r = await s.send('Runtime.evaluate', { expression, returnByValue: true });
	return r.result?.result?.value;
}

async function renderer() {
	const created = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
	const s = session(created.webSocketDebuggerUrl);
	await s.open;
	const name = await evaluate(s, `(() => { const gl = document.createElement('canvas').getContext('webgl2');
		if (!gl) return 'no WebGL2 context';
		const info = gl.getExtension('WEBGL_debug_renderer_info');
		return gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER); })()`);
	s.close();
	await fetch(`http://127.0.0.1:${port}/json/close/${created.id}`);
	return name;
}

async function openPage(query) {
	const created = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
	const s = session(created.webSocketDebuggerUrl);
	await s.open;
	await s.send('Runtime.enable');
	await s.send('Page.navigate', { url: `${runnerUrl}?${query}` });
	const started = Date.now();
	let verdict = 'wait';
	let done = null;
	let exceptionAt = null;
	while (verdict === 'wait') {
		await sleep(100);
		done = await evaluate(s, 'window.voidDone');
		if (done === undefined) done = null;
		if (exceptionAt === null && s.logs.some((l) => l.startsWith('EXCEPTION'))) exceptionAt = Date.now() - started;
		verdict = waitVerdict(done, Date.now() - started, exceptionAt);
	}
	const exception = (s.logs.find((l) => l.startsWith('EXCEPTION')) ?? '').replace(/^EXCEPTION /, '');
	const close = async () => {
		s.close();
		await fetch(`http://127.0.0.1:${port}/json/close/${created.id}`);
	};
	return { s, done, verdict, exception, ms: Date.now() - started, close };
}

function printTail(logs) {
	for (const line of logs.slice(-logTailLines)) console.log(`  | ${line}`);
}

async function listScenes() {
	const page = await openPage('list=1');
	const scenes = parseList(page.s.logs);
	if (page.verdict !== 'done' || page.done !== 0 || scenes.length === 0) {
		const why = page.verdict === 'threw' ? `threw ${page.exception.split('\n')[0]}`
			: page.verdict === 'timeout' ? `timed out after ${sceneTimeoutMs} ms` : `exited ${page.done}`;
		console.log(`FAIL the runner listed no scenes: it ${why} in the browser; its log ends:`);
		printTail(page.s.logs);
	}
	await page.close();
	return scenes;
}

async function capture(scene) {
	const dir = `out/golden/${backend}/${dirname(scene.name)}`;
	const page = await openPage(`scene=${scene.index}&w=${scene.w}&h=${scene.h}&dir=${encodeURIComponent(dir)}`);
	const { s, done } = page;
	const path = `${dir}/${scene.name.split('/').pop()}.png`;
	let wrote = false;
	if (done === 0) {
		// An emscripten runner wrote the PNG into its file system; a --target=js runner handed its one
		// capture over as voidCaptures (tests/capture/captureApi.jms), keyed by the path it would write.
		const read = await evaluate(s, `(() => {
			const b64 = (b) => { let t = ''; for (let i = 0; i < b.length; i++) t += String.fromCharCode(b[i]); return btoa(t); };
			if (typeof FS !== 'undefined') return { png: b64(FS.readFile(${JSON.stringify(path)})) };
			const c = Object.values(window.voidCaptures ?? {});
			return c.length === 1 ? { width: c[0].width, height: c[0].height, rgba: b64(c[0].rgba) } : null; })()`);
		if (read) {
			mkdirSync(dir, { recursive: true });
			writeFileSync(path, read.png ? Buffer.from(read.png, 'base64')
				: encodePng(read.width, read.height, Buffer.from(read.rgba, 'base64')));
			wrote = true;
		}
	}
	const ok = done === 0 && wrote;
	const shown = ok ? /^(CAPTURED|FAIL|SKIP)/ : /^(CAPTURED|FAIL|SKIP|EXCEPTION)/;
	for (const line of s.logs) {
		if (shown.test(line)) console.log(line);
	}
	if (page.verdict === 'threw') console.log(`FAIL ${scene.name} threw in the browser and never finished`);
	else if (page.verdict === 'timeout') console.log(`FAIL ${scene.name} timed out after ${sceneTimeoutMs} ms in the browser`);
	else if (done !== 0) console.log(`FAIL ${scene.name} exited ${done} in the browser`);
	else if (!wrote) console.log(`FAIL ${scene.name} reported a capture but ${path} could not be read`);
	if (!ok) printTail(s.logs);
	await page.close();
	return { name: scene.name, verdict: page.verdict, exception: page.exception, ms: page.ms, ok };
}

let status = 0;
try {
	await waitForBrowser();
	console.log(`RENDERER ${await renderer()}`);
	const listed = await listScenes();
	const scenes = selectScenes(listed, prefixes);
	if (listed.length === 0) status = 1;
	else if (scenes.length === 0) {
		console.log(`FAIL no scene matched the filter ${prefixes.join(' ')} — nothing was captured`);
		status = 1;
	}
	const outcomes = [];
	for (const scene of scenes) {
		outcomes.push(await capture(scene));
		if (shouldAbort(outcomes)) {
			console.log(`ABORT ${abortAfterAlike} scenes in a row ${alikeKey(outcomes.at(-1))}; `
				+ `the other ${scenes.length - outcomes.length} scenes are not run`);
			status = 1;
			break;
		}
	}
	if (outcomes.length > 0) {
		const times = outcomes.map((o) => o.ms).sort((a, b) => a - b);
		const slowest = outcomes.reduce((a, b) => (b.ms > a.ms ? b : a));
		console.log(`TIMES median ${times[times.length >> 1]} ms, slowest ${slowest.ms} ms (${slowest.name}), `
			+ `limit ${sceneTimeoutMs} ms`);
	}
	console.log(`captured ${outcomes.filter((o) => o.ok).length} of ${scenes.length} scenes`);
} finally {
	browser.kill();
}
process.exit(status);
