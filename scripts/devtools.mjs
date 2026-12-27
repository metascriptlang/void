// A headless Chrome of the caller's own, driven over DevTools. The port is 0 and read back from the
// profile, and a closed socket ends every call that waits on it, as Playwright does
// (packages/playwright-core/src/server/chromium/chromium.ts:227,451 and crConnection.ts:150-210
// @5c5b535).
import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { chromePath } from './chromePath.mjs';

const openTimeoutMs = 30000;
const commandTimeoutMs = 60000;

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// One page of it. `lineOf(method, params)` answers the line an event adds to `logs`, or undefined.
async function attach(url, lineOf, closeTab) {
	const ws = new WebSocket(url);
	const logs = [];
	const pending = new Map();
	let next = 1;
	ws.onmessage = (event) => {
		const message = JSON.parse(event.data);
		if (pending.has(message.id)) {
			pending.get(message.id).resolve(message);
			pending.delete(message.id);
		} else if (message.method) {
			const line = lineOf(message.method, message.params);
			if (line !== undefined) logs.push(line);
		}
	};
	ws.onclose = () => {
		for (const { reject } of pending.values()) reject(new Error('Chrome closed the DevTools socket of the page'));
		pending.clear();
	};
	const send = async (method, params = {}) => {
		if (ws.readyState !== WebSocket.OPEN) throw new Error(`${method} on a page whose DevTools socket is closed`);
		const id = next++;
		let timer;
		try {
			return await new Promise((resolve, reject) => {
				pending.set(id, { resolve, reject });
				timer = setTimeout(() => reject(new Error(`no answer to ${method} in ${commandTimeoutMs / 1000} s`)), commandTimeoutMs);
				ws.send(JSON.stringify({ id, method, params }));
			});
		} finally {
			clearTimeout(timer);
			pending.delete(id);
		}
	};
	await new Promise((resolve, reject) => {
		ws.onopen = resolve;
		ws.onerror = () => reject(new Error('the DevTools socket of the page did not open'));
	});
	return {
		logs, send,
		evaluate: async (expression) =>
			(await send('Runtime.evaluate', { expression, returnByValue: true })).result?.result?.value,
		close: async () => {
			ws.close();
			await closeTab();
		},
	};
}

// A browser outlives the process that started it, so a driver that throws or is stopped ends its own
// first, as Playwright's packages/utils/processLauncher.ts:114-210 does @5c5b535.
const running = new Set();
let watching = false;

function endWithDriver(end) {
	running.add(end);
	if (watching) return;
	watching = true;
	process.on('exit', () => { for (const each of running) each(); });
	for (const [signal, code] of [['SIGHUP', 129], ['SIGINT', 130], ['SIGTERM', 143]]) {
		process.on(signal, () => process.exit(code));
	}
}

// For a new profile Chrome on Windows tries an empty password, a failed logon (event 4625), and ten in
// ten minutes lock the account of the host.
const windowsPasswordAlreadyChecked = JSON.stringify({
	password_manager: { os_password_blank: false, os_password_last_changed: '99999999999999999' },
});

export async function openChrome(name, flags = []) {
	const profile = mkdtempSync(join(tmpdir(), `void-${name}-`));
	writeFileSync(join(profile, 'Local State'), windowsPasswordAlreadyChecked);
	const browser = spawn(chromePath(), [
		'--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
		'--password-store=basic', '--no-first-run', ...flags, 'about:blank',
	], { stdio: 'ignore' });
	const gone = new Promise((exited) => browser.once('exit', exited));
	const removeProfile = () => rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
	const end = () => {
		browser.kill('SIGKILL');
		try { removeProfile(); } catch {}
	};
	endWithDriver(end);
	const close = async () => {
		browser.kill();
		await gone;
		running.delete(end);
		removeProfile();
	};
	const ask = (path, init) => fetch(`http://127.0.0.1:${port}/json/${path}`, init);
	let port = null;
	let first = null;
	for (let waited = 0; waited < openTimeoutMs && first === null; waited += 100) {
		if (browser.exitCode !== null) break;
		try {
			port = Number(readFileSync(join(profile, 'DevToolsActivePort'), 'utf8').split('\n')[0]);
			first = (await (await ask('list')).json()).find((target) => target.type === 'page') ?? null;
		} catch {}
		if (first === null) await sleep(100);
	}
	if (first === null) {
		const exited = browser.exitCode;
		await close();
		throw new Error(`Chrome ${exited === null ? 'did not open' : `exited with code ${exited} before it opened`} its DevTools port`);
	}
	return {
		port, close,
		firstPage: (lineOf) => attach(first.webSocketDebuggerUrl, lineOf, async () => {}),
		newPage: async (lineOf) => {
			const target = await (await ask('new?about:blank', { method: 'PUT' })).json();
			const closeTab = () => ask(`close/${target.id}`).catch(() => {});
			return attach(target.webSocketDebuggerUrl, lineOf, closeTab);
		},
	};
}
