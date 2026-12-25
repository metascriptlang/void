// Builds every implementation of a bench scene, runs each in headless Chrome, and writes what it
// measured to bench/web/baseline/. bench/web/README.md says what is measured and how to read it.
//
//   node bench/web/run.mjs [--scene sprites] [--only void-js-webgpu,pixi-webgl] [--runs 3] [--count 10000] [--frames 600] [--phases rewrite,scroll] [--no-build]
import { execFileSync } from 'node:child_process';
import { createReadStream, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { cpus, hostname, loadavg } from 'node:os';
import { dirname, extname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { createRequire } from 'node:module';
import { build } from 'esbuild';
import { COUNT, SIZE } from './cases/sprites/scene.js';
import { TEXTURES } from './cases/spritesMixed/scene.js';
import { openChrome, sleep } from '../../scripts/devtools.mjs';

const benchDir = dirname(fileURLToPath(import.meta.url));
const root = resolve(benchDir, '..', '..');
const outDir = join(root, 'out', 'bench');
const runTimeoutMs = 90000;
const args = process.argv.slice(2);
const option = (name, fallback) => { const i = args.indexOf(name); return i < 0 ? fallback : args[i + 1]; };
const birds = Number(option('--count', '10000'));
const frames = Number(option('--frames', '600'));
const scenes = {
	sprites: `bench.scene sprites count=${COUNT} size=${SIZE}`,
	spritesMixed: `bench.scene spritesMixed count=${COUNT} size=${SIZE} textures=${TEXTURES}`,
	birds: `bench.scene birds count=${birds}`,
	appShader: 'bench.scene appShader',
	editor: 'bench.scene editor',
	terminal: 'bench.scene terminal',
};

const scene = option('--scene', 'sprites');
const runs = Number(option('--runs', '3'));
if (!(scene in scenes)) throw new Error(`no scene ${scene}; scenes: ${Object.keys(scenes).join(', ')}`);

// A scene that Void draws beside one other program: `region` is where both draw from their first frame on,
// `env` what Void's half reads, `args` the script that tells the other half the same, `paced` keeps Chrome's frame limit.
const besideBevy = (example, region, env, flags) => ({
	rival: 'bevy', canvas: [1800, 1080], region, flags, build: (backend, dir) => ['bench/web/cases/buildBevy.sh', backend, dir, example, scene],
	env: { ...env, BENCH_IMAGE: 'icon.png', BENCH_SECONDS: '600' }, preload: `${process.env.BEVY_SRC}/assets/branding/icon.png@icon.png`,
	args: () => `globalThis.bevymarkArgs = () => '--benchmark --waves 1 --ordered-z --per-wave ${birds}';`,
});
const onlyPhases = option('--phases', '');
const besideGpui = (phases) => ({
	rival: 'gpui', canvas: [1280, 720], region: { x: 0, y: 0, w: 400, h: 200 }, flags: '', paced: true,
	phases: onlyPhases ? onlyPhases.split(',').length : phases,
	build: (_, dir) => ['tests/bench/gpuiParity/buildGpui.sh', 'web', dir, scene],
	env: { VOID_BENCH_CASE: scene, VOID_BENCH_EVERY: process.env.BENCH_VOID_EVERY || '1', VOID_BENCH_PHASES: onlyPhases }, preload: 'tests/fonts/cascadiaSubset.ttf',
	args: (backend) => `const env = ${JSON.stringify({ GPUI_BENCH_CASE: scene, GPUI_BENCH_BACKEND: backend, ...(onlyPhases ? { GPUI_BENCH_PHASES: onlyPhases } : {}) })};
globalThis.benchEnv = (name) => env[name];`,
});
const pair = {
	birds: () => besideBevy('bevymark', { x: 0, y: 0, w: 400, h: 400 }, { BENCH_COUNT: `${birds}` }, ''),
	appShader: () => besideBevy('shader_material_2d', { x: 0, y: 0, w: 1280, h: 720 }, { BENCH_COUNT: '1', BENCH_BIRD_TENTHS: '1280' }, ' -d:benchMaterial'),
	editor: () => besideGpui(5),
	terminal: () => besideGpui(7),
}[scene]?.() ?? null;
const [width, height] = pair?.canvas ?? [1280, 720];

// One entry per library and backend. `dir` is what the page downloads, `page` the tags that load it.
const voidWasm = (backend) => ({
	dir: join(outDir, 'void', backend === 'webgpu' ? 'wgpu' : 'gl'),
	page: `<script>window.Module = { canvas: document.getElementById('canvas') };</script><script src="${scene}.js"></script>`,
});
const voidJs = (backend) => ({
	dir: join(outDir, 'void', backend === 'webgpu' ? 'js-wgpu' : 'js-gl'),
	page: `<script src="${scene}Web.js"></script>`,
});
const library = (name) => (backend) => ({
	dir: join(outDir, `${name}-${backend}`),
	page: `<script type="module" src="${scene}.js"></script>`,
	bundle: { entry: join(benchDir, 'cases', scene, `${name}.js`), backend },
});
// The page configures a pair, since a wasm program has no command line or environment.
const said = `console.log(${JSON.stringify(scenes[scene])});`;
const voidOfPair = (backend) => ({
	dir: voidWasm(backend).dir,
	page: `<script>${said}
window.Module = { canvas: document.getElementById('canvas'), preRun: [(m) => {
	Object.assign(m.ENV, ${JSON.stringify(pair.env)});
}] };</script><script src="${scene}.js"></script>`,
});
const rivalOfPair = (backend) => ({
	dir: join(outDir, `${pair.rival}-${backend}`), build: pair.build(backend, join(outDir, `${pair.rival}-${backend}`)), ownCanvas: true,
	page: `<script>${said}
${pair.args(backend)}</script>
<script type="module">import init from './${scene}.js'; await init();</script>`,
});
const implementations = {};
for (const backend of ['webgpu', 'webgl']) {
	if (pair !== null) {
		implementations[`void-wasm-${backend}`] = voidOfPair(backend);
		implementations[`${pair.rival}-${backend}`] = rivalOfPair(backend);
		continue;
	}
	implementations[`void-wasm-${backend}`] = voidWasm(backend);
	implementations[`void-js-${backend}`] = voidJs(backend);
	implementations[`pixi-${backend}`] = library('pixi')(backend);
	implementations[`three-${backend}`] = library('three')(backend);
}
const only = option('--only', null);
const chosen = only === null ? Object.keys(implementations) : only.split(',');
for (const name of chosen) if (!(name in implementations)) throw new Error(`no implementation ${name}`);

const buildErrors = {};
const voidBackends = { 'void-wasm-webgpu': 'wgpu', 'void-wasm-webgl': 'gl', 'void-js-webgpu': 'js-wgpu', 'void-js-webgl': 'js-gl' };

async function buildOne(name) {
	const impl = implementations[name];
	rmSync(impl.dir, { recursive: true, force: true });
	if (impl.build) {
		execFileSync('sh', impl.build, { cwd: root, stdio: 'inherit' });
		return;
	}
	if (name in voidBackends) {
		const logs = join(outDir, 'logs');
		mkdirSync(logs, { recursive: true });
		execFileSync('sh', ['scripts/build-web.sh'], {
			cwd: root, stdio: 'inherit',
			env: {
				...process.env, VOID_WEB_MSCFLAGS: (process.env.BENCH_VOID_MSCFLAGS || '--release') + (pair?.flags ?? ''), VOID_WEB_ENTRY: `bench/web/cases/${scene}/void/${scene}.ms`,
				VOID_WEB_JS_ENTRY: `bench/web/cases/${scene}/void/${scene}Web.jms`, VOID_WEB_DEST: join(outDir, 'void'), VOID_WEB_LOGDIR: logs,
				VOID_WEB_PRELOAD: pair === null ? '' : `--preload-file ${pair.preload} -sEXPORTED_RUNTIME_METHODS=ENV`, VOID_WEB_JS_ASSETS: '', VOID_WEB_BACKENDS: voidBackends[name],
			},
		});
		return;
	}
	const b = impl.bundle;
	await build({
		entryPoints: [b.entry], bundle: true, format: 'esm', target: 'es2022', minify: true, logLevel: 'warning',
		define: { BENCH_BACKEND: JSON.stringify(b.backend) }, outfile: join(impl.dir, `${scene}.js`),
		alias: b.backend === 'webgpu'
			? { three: createRequire(import.meta.url).resolve('three/webgpu'), 'bench-three-renderer': join(benchDir, 'cases', 'threeRendererWebgpu.js') }
			: { 'bench-three-renderer': join(benchDir, 'cases', 'threeRendererWebgl.js') },
	});
}

async function buildAll() {
	for (const name of chosen) {
		try {
			await buildOne(name);
		} catch (e) {
			rmSync(implementations[name].dir, { recursive: true, force: true });
			buildErrors[name] = name in voidBackends
				? `build failed, log out/bench/logs/void_web_${voidBackends[name]}.log`
				: `build failed: ${String(e.message).split('\n')[0]}`;
		}
	}
}

function bytes(dir) {
	let raw = 0, gzip = 0;
	const walk = (d) => {
		for (const entry of readdirSync(d)) {
			const path = join(d, entry);
			if (statSync(path).isDirectory()) { walk(path); continue; }
			const data = readFileSync(path);
			raw += data.length;
			gzip += gzipSync(data, { level: 9 }).length;
		}
	};
	walk(dir);
	return { raw, gzip };
}

const types = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html', '.png': 'image/png' };
const page = (impl) => `<!DOCTYPE html><meta charset="utf-8"><body style="margin:0;background:#000">
${impl.ownCanvas ? '' : `<canvas id="canvas" width="${width}" height="${height}" style="display:block;width:${width}px;height:${height}px"></canvas>`}
<script>window.benchSpan = { warmup: ${pair?.phases ? 20 : Math.round(frames / 5)}, frames: ${frames}, region: ${JSON.stringify(pair?.region ?? null)}, phases: ${pair?.phases ?? 0} };</script>
<script src="/driver.js"></script>
${impl.page}`;

function serve(impl) {
	const server = createServer((req, res) => {
		const path = new URL(req.url, 'http://x').pathname;
		res.setHeader('cross-origin-opener-policy', 'same-origin');
		res.setHeader('cross-origin-embedder-policy', 'require-corp');
		if (path === '/') { res.setHeader('content-type', types['.html']); res.end(page(impl)); return; }
		const file = path === '/driver.js' ? join(benchDir, 'driver.js') : join(impl.dir, path.slice(1));
		if (!file.startsWith(impl.dir) && file !== join(benchDir, 'driver.js') || !existsSync(file)) { res.statusCode = 404; res.end(); return; }
		res.setHeader('content-type', types[extname(file)] ?? 'application/octet-stream');
		createReadStream(file).pipe(res);
	});
	return new Promise((done) => server.listen(0, '127.0.0.1', () => done(server)));
}

let chromeVersion = null;

function lineOf(method, params) {
	if (method === 'Runtime.consoleAPICalled') return params.args.map((a) => a.value ?? a.description ?? '').join(' ');
	if (method === 'Runtime.exceptionThrown') return `EXCEPTION ${params.exceptionDetails.exception?.description ?? params.exceptionDetails.text}`;
}

// What the page's own process retires in the measured frames of each phase, on a Mac. A count does not
// move with the clock its core happens to run at, as the time of a page that mostly waits does.
const counter = process.platform === 'darwin' && pair?.phases ? join(outDir, 'processCount') : null;

async function pageProcesses(port) {
	const { webSocketDebuggerUrl } = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
	const browser = new WebSocket(webSocketDebuggerUrl);
	await new Promise((open, fail) => { browser.onopen = open; browser.onerror = fail; });
	const answer = new Promise((done) => { browser.onmessage = (event) => done(JSON.parse(event.data)); });
	browser.send(JSON.stringify({ id: 1, method: 'SystemInfo.getProcessInfo' }));
	const { result } = await answer;
	browser.close();
	return result.processInfo.filter((p) => p.type === 'renderer').map((p) => String(p.id));
}

function phaseCounter() {
	const counts = [];
	let pids = [], before = null, frames = 0;
	const read = () => execFileSync(counter, pids, { encoding: 'utf8' }).trim().split('\n').map((line) => line.split(' ').map(Number));
	return {
		counts,
		follow: (port) => pageProcesses(port).then((found) => { pids = found; }),
		hear: (line) => {
			if (line?.startsWith('SAMPLE ') && frames++ === 0) before = read();
			if (!line?.startsWith('PHASE_DONE ')) return;
			// Chrome keeps spare page processes, so the page's is the one that worked.
			const spent = read().flatMap(([pid, ...now]) => {
				const then = before.find((row) => row[0] === pid);
				return then ? [now.map((n, i) => (n - then[i + 1]) / 1e6 / (frames - 1))] : [];
			}).sort((a, b) => b[0] - a[0]);
			counts.push({ instructionsM: spent[0][0], cyclesM: spent[0][1] });
			frames = 0;
		},
	};
}

async function runOnce(impl) {
	const loadBefore = loadavg()[0];
	const server = await serve(impl);
	let chrome = null;
	try {
		chrome = await openChrome('bench', [
			'--force-device-scale-factor=1', `--window-size=${width},${height}`, '--enable-precise-memory-info', '--enable-blink-features=ForceEagerMeasureMemory',
			...(pair?.paced ? [] : ['--disable-gpu-vsync', '--disable-frame-rate-limit']),
		]);
		chromeVersion ??= (await (await fetch(`http://127.0.0.1:${chrome.port}/json/version`)).json()).Browser;
		const counting = counter ? phaseCounter() : null;
		const { logs, send, evaluate } = await chrome.firstPage((method, params) => {
			const line = lineOf(method, params);
			counting?.hear(line);
			return line;
		});
		await send('Runtime.enable');
		await send('Performance.enable');
		const profileMs = Number(process.env.BENCH_PROFILE_MS || 0);
		if (profileMs > 0) { await send('Profiler.enable'); await send('Profiler.start'); }
		await send('Page.navigate', { url: `http://127.0.0.1:${server.address().port}/` });
		await counting?.follow(chrome.port);
		const started = Date.now();
		if (profileMs > 0) {
			await sleep(profileMs);
			const { profile: cpu } = (await send('Profiler.stop')).result;
			mkdirSync(join(outDir, 'profiles'), { recursive: true });
			writeFileSync(join(outDir, 'profiles', `${scene}-${impl.name}.cpuprofile`), JSON.stringify(cpu));
		}
		// The main thread's whole time a frame, the page's own tasks beside its frame callbacks included.
		const busyAt = async () => {
			const { metrics } = (await send('Performance.getMetrics')).result;
			return { frames: await evaluate('window.benchProgress().seen'), seconds: metrics.find((m) => m.name === 'TaskDuration').value };
		};
		let warm = null;
		let result = null;
		while (result === null && Date.now() - started < runTimeoutMs) {
			await sleep(250);
			if (warm === null && await evaluate('window.benchProgress().warm')) warm = await busyAt();
			result = await evaluate('window.benchResult');
			if (result !== null) break;
			const errors = (await evaluate('window.benchErrors')) ?? [];
			const thrown = logs.filter((l) => l.startsWith('EXCEPTION'));
			if (errors.length > 0 || thrown.length > 0) return { stopped: [...errors, ...thrown][0].split('\n').slice(0, 3).join(' | ') };
		}
		if (result === null) {
			const progress = await evaluate('JSON.stringify(window.benchProgress())');
			return { stopped: `no result after ${runTimeoutMs} ms, progress ${progress}; console: ${logs.slice(-3).join(' | ')}` };
		}
		const end = await busyAt();
		const held = (await send('Runtime.evaluate', {
			expression: 'performance.measureUserAgentSpecificMemory().then((m) => m.bytes)', awaitPromise: true, returnByValue: true,
		})).result?.result?.value;
		result.pageMB = held === undefined ? null : held / 1048576;
		if (counting) result.phases = result.phases.map((phase, i) => ({ ...phase, ...counting.counts[i] }));
		result.mainThreadMs = warm === null || end.frames === warm.frames
			? null : (end.seconds - warm.seconds) * 1000 / (end.frames - warm.frames);
		const shot = (await send('Page.captureScreenshot', { format: 'png' })).result?.data;
		if (shot) { mkdirSync(join(outDir, 'shots'), { recursive: true }); writeFileSync(join(outDir, 'shots', `${impl.name}.png`), Buffer.from(shot, 'base64')); }
		if (!logs.includes(scenes[scene])) return { stopped: `scene row missing or different; want "${scenes[scene]}", console: ${logs.filter((l) => l.startsWith('bench.')).join(' | ')}` };
		return { ...result, load: Math.max(loadBefore, loadavg()[0]) };
	} finally {
		await chrome?.close();
		server.close();
	}
}

const median = (v) => { const s = [...v].sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; };

if (!args.includes('--no-build')) await buildAll();
if (counter) { mkdirSync(outDir, { recursive: true }); execFileSync('clang', ['-O2', join(benchDir, 'processCount.c'), '-o', counter]); }
// Rounds, each in the other order from the one before, so a load that drifts falls on every implementation alike.
const taken = new Map(chosen.map((name) => {
	const impl = { ...implementations[name], name };
	const size = existsSync(impl.dir) ? bytes(impl.dir) : null;
	return [name, { impl, size, samples: [], stopped: buildErrors[name] ?? (size === null ? `not built: ${impl.dir}` : null) }];
}));
for (let round = 0; round < runs; round++) {
	for (const name of round % 2 === 0 ? chosen : [...chosen].reverse()) {
		const side = taken.get(name);
		if (side.stopped !== null) continue;
		const r = await runOnce(side.impl);
		if (r.stopped) side.stopped = r.stopped; else side.samples.push(r);
	}
}
const rows = [];
for (const [name, { size, samples, stopped }] of taken) {
	const row = { implementation: name, bytes: size, stopped };
	if (stopped === null) {
		for (const key of ['firstFrameMs', 'firstSceneMs', 'cpuMedianMs', 'cpuP95Ms', 'mainThreadMs', 'intervalMedianMs', 'intervalP95Ms', 'jsHeapMB', 'pageMB']) {
			row[key] = samples[0][key] == null ? null : median(samples.map((s) => s[key]));
		}
		if (pair?.phases) {
			row.phases = samples[0].phases.map(({ name }, i) => ({
				name, cpuRunsMs: samples.map((s) => s.phases[i].cpuMedianMs), intervalRunsMs: samples.map((s) => s.phases[i].intervalMedianMs),
				...(counter ? { cyclesRunsM: samples.map((s) => s.phases[i].cyclesM), instructionsRunsM: samples.map((s) => s.phases[i].instructionsM) } : {}),
			}));
		} else {
			row.cpuRunsMs = samples.map((s) => s.cpuMedianMs);
			row.intervalRunsMs = samples.map((s) => s.intervalMedianMs);
		}
		row.isolated = samples.every((s) => s.isolated);
		row.loadMax = Math.max(...samples.map((s) => s.load));
	}
	rows.push(row);
	console.log(JSON.stringify(row));
}

const pkg = JSON.parse(readFileSync(join(benchDir, 'package.json'), 'utf8')).devDependencies;
let msc = null;
try { msc = execFileSync('msc', ['--version'], { encoding: 'utf8' }).replace(/\x1b\[[0-9;]*m/g, '').trim(); } catch {}
const record = {
	scene, frames, count: { birds, appShader: 1, editor: 1, terminal: 1 }[scene] ?? COUNT, date: new Date().toISOString(), host: process.env.BENCH_HOST || hostname(), cores: cpus().length, chrome: chromeVersion, runs,
	void: process.env.BENCH_VOID_COMMIT || null, msc: process.env.BENCH_MSC || msc, three: pkg.three, pixi: pkg['pixi.js'], rows,
};
mkdirSync(join(benchDir, 'baseline'), { recursive: true });
const file = join(benchDir, 'baseline', `${scene === 'birds' ? `birds${birds}` : scene}-${record.host}-${record.date.slice(0, 10)}.json`);
writeFileSync(file, JSON.stringify(record, null, '\t') + '\n');

const fmt = (v, d = 2) => v === null || v === undefined ? '—' : v.toFixed(d);
console.log(`\n${scene} of ${record.count} on ${record.host}, ${record.chrome}, ${runs} runs, medians`);
console.log('| implementation | gzip KB | first frame ms | first scene ms | CPU/frame ms (p95) | main thread ms | frame interval ms (p95) | JS heap MB | page MB | load |');
console.log('|---|---|---|---|---|---|---|---|---|---|');
for (const r of rows) {
	if (r.stopped) { console.log(`| ${r.implementation} | ${r.bytes ? fmt(r.bytes.gzip / 1024, 1) : '—'} | stopped: ${r.stopped} | | | | | | | |`); continue; }
	console.log(`| ${r.implementation} | ${fmt(r.bytes.gzip / 1024, 1)} | ${fmt(r.firstFrameMs, 0)} | ${fmt(r.firstSceneMs, 0)} | ${fmt(r.cpuMedianMs)} (${fmt(r.cpuP95Ms)}) | ${fmt(r.mainThreadMs)} | ${fmt(r.intervalMedianMs)} (${fmt(r.intervalP95Ms)}) | ${fmt(r.jsHeapMB, 1)} | ${fmt(r.pageMB, 1)} | ${fmt(r.loadMax, 1)} |`);
}
for (const r of rows) for (const p of r.phases ?? []) console.log(`${r.implementation} ${p.name}: CPU ${p.cpuRunsMs.map((v) => fmt(v)).join(' ')} ms, interval ${p.intervalRunsMs.map((v) => fmt(v)).join(' ')} ms${p.cyclesRunsM ? `, page process ${p.cyclesRunsM.map((v) => fmt(v)).join(' ')} M cycles, ${p.instructionsRunsM.map((v) => fmt(v)).join(' ')} M instructions` : ''}`);
console.log(`\nwritten ${file}`);
