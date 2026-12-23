// Runs void3d's readback checks in headless Chrome over DevTools: one page per run, the run's
// VOID_* settings in the query (tests/integration/web/runner3d.html puts them in ENV), its verdict
// the window.voidDone the capture library sets (tests/capture/capture.c voidCaptureExit).
import { spawn } from 'node:child_process';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { chromePath } from './chromePath.mjs';

const [baseUrl, ...runs] = process.argv.slice(2);
const chrome = chromePath();
const port = Number(process.env.VOID_CDP_PORT || 9338);
const runTimeoutMs = 60000;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const profile = mkdtempSync(join(tmpdir(), 'void3d-cdp-'));
const browser = spawn(chrome, [
	'--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
	'--password-store=basic', '--force-device-scale-factor=1', '--window-size=1024,768', '--no-first-run', 'about:blank',
], { stdio: 'ignore' });

async function waitForBrowser() {
	for (let waited = 0; waited < runTimeoutMs; waited += 100) {
		try {
			if ((await fetch(`http://127.0.0.1:${port}/json/version`)).ok) return;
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
		} else if (msg.method === 'Log.entryAdded') {
			logs.push(`BROWSER ${msg.params.entry.text}`);
		} else if (msg.method === 'Runtime.exceptionThrown') {
			const details = msg.params.exceptionDetails;
			logs.push(`EXCEPTION ${details.text} ${details.exception?.description ?? ''}`);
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

async function evaluate(s, expression) {
	const r = await s.send('Runtime.evaluate', { expression, returnByValue: true });
	return r.result?.result?.value;
}

// A run is name or name:VOID_SETTING=value; name@wgpu runs the WebGPU build instead of WebGL2.
async function run(spec) {
	const [head, setting] = spec.split(':');
	const [name, backend = 'gl'] = head.split('@');
	const query = `entry=${name}` + (setting ? `&${setting}` : '');
	const created = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
	const s = session(created.webSocketDebuggerUrl);
	await s.open;
	await s.send('Runtime.enable');
	await s.send('Log.enable');
	await s.send('Page.navigate', { url: `${baseUrl}/${name}/${backend}/runner3d.html?${query}` });
	let done = null;
	for (let waited = 0; waited < runTimeoutMs && done === null; waited += 100) {
		await sleep(100);
		done = await evaluate(s, 'window.voidDone');
		if (done === undefined) done = null;
	}
	for (const line of s.logs) {
		if (process.env.VOID_WEB3D_LOGS || /^(PASS|FAIL|EXCEPTION|webgpu: )/.test(line)) console.log(`${spec}\t${line}`);
	}
	if (done === null) console.log(`RUN ${spec} timed out after ${runTimeoutMs} ms`);
	else console.log(`RUN ${spec} exited ${done}`);
	const failed = s.logs.some((line) => /^FAIL /.test(line)
		|| (/^EXCEPTION /.test(line) && line !== 'EXCEPTION Uncaught ExitStatus'));
	const passed = done === 0 && !failed && s.logs.some((line) => /^PASS /.test(line));
	console.log(`RESULT ${spec} ${passed ? 'PASS' : 'FAIL'}`);
	if (!passed) process.exitCode = 1;
	s.close();
	await fetch(`http://127.0.0.1:${port}/json/close/${created.id}`);
}

try {
	await waitForBrowser();
	for (const spec of runs) await run(spec);
} finally {
	browser.kill();
}
