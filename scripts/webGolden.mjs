import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { crc32, deflateSync } from 'node:zlib';

const [runnerUrl, listPath, backend] = process.argv.slice(2);
const chrome = process.env.CHROME || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const port = Number(process.env.VOID_CDP_PORT || 9337);
const sceneTimeoutMs = 30000;

const scenes = readFileSync(listPath, 'utf8').split(/\r?\n/).filter(Boolean).map((line, index) => {
	const [name, , w, h] = line.split('\t');
	return { index, name, w: Number(w), h: Number(h) };
});

const profile = mkdtempSync(join(tmpdir(), 'void-cdp-'));
const browser = spawn(chrome, [
	'--headless=new', '--enable-unsafe-webgpu', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
	'--force-device-scale-factor=1', '--window-size=1024,768', '--no-first-run', 'about:blank',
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

async function capture(scene) {
	const dir = `out/golden/${backend}/${dirname(scene.name)}`;
	const query = `scene=${scene.index}&w=${scene.w}&h=${scene.h}&dir=${encodeURIComponent(dir)}`;
	const created = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
	const s = session(created.webSocketDebuggerUrl);
	await s.open;
	await s.send('Runtime.enable');
	await s.send('Page.navigate', { url: `${runnerUrl}?${query}` });
	let done = null;
	for (let waited = 0; waited < sceneTimeoutMs && done === null; waited += 100) {
		await sleep(100);
		done = await evaluate(s, 'window.voidDone');
		if (done === undefined) done = null;
	}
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
	const shown = done === 0 && wrote ? /^(CAPTURED|FAIL|SKIP)/ : /^(CAPTURED|FAIL|SKIP|EXCEPTION)/;
	for (const line of s.logs) {
		if (shown.test(line)) console.log(line);
	}
	if (done === null) console.log(`FAIL ${scene.name} timed out after ${sceneTimeoutMs} ms in the browser`);
	else if (done !== 0) console.log(`FAIL ${scene.name} exited ${done} in the browser`);
	else if (!wrote) console.log(`FAIL ${scene.name} reported a capture but ${path} could not be read`);
	s.close();
	await fetch(`http://127.0.0.1:${port}/json/close/${created.id}`);
}

try {
	await waitForBrowser();
	console.log(`RENDERER ${await renderer()}`);
	for (const scene of scenes) await capture(scene);
} finally {
	browser.kill();
}
