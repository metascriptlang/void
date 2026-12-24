import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { openChrome } from './devtools.mjs';

test('two browsers open at once are each their own', async () => {
	const [one, other] = await Promise.all([openChrome('devtools'), openChrome('devtools')]);
	try {
		assert.notEqual(one.port, other.port);
		const page = await one.newPage(() => undefined);
		await other.close();
		assert.equal(await page.evaluate('1 + 1'), 2);
	} finally {
		await Promise.all([one.close(), other.close()]);
	}
});

test('a call waiting on a browser that goes away ends at once, and so does the next', { timeout: 20000 }, async () => {
	const chrome = await openChrome('devtools');
	const page = await chrome.newPage(() => undefined);
	const waiting = page.send('Runtime.evaluate', { expression: 'new Promise(() => {})', awaitPromise: true });
	const ended = assert.rejects(waiting, /closed the DevTools socket/);
	await chrome.close();
	await ended;
	await assert.rejects(page.evaluate('1'), /socket is closed/);
	await page.close();
});

// A driver in a process of its own: opens a browser, says its port, then does `ending`.
async function endedDriver(ending, stop) {
	const driver = spawn(process.execPath, ['--input-type=module', '-e',
		`import { openChrome } from ${JSON.stringify(new URL('./devtools.mjs', import.meta.url).href)};
		console.log((await openChrome('devtools')).port); ${ending}`], { stdio: ['ignore', 'pipe', 'ignore'] });
	const port = Number(String((await once(driver.stdout, 'data'))[0]));
	const exited = once(driver, 'exit');
	await fetch(`http://127.0.0.1:${port}/json/version`);
	stop(driver);
	await exited;
	return port;
}

const answers = (port) => fetch(`http://127.0.0.1:${port}/json/version`).then(() => true, () => false);

test('a driver that throws takes its browser along', { timeout: 40000 }, async () => {
	const port = await endedDriver(`setTimeout(() => { throw new Error('the check broke'); }, 500);`, () => {});
	assert.equal(await answers(port), false);
});

test('a driver that is stopped takes its browser along', { timeout: 40000, skip: process.platform === 'win32' }, async () => {
	for (const signal of ['SIGTERM', 'SIGHUP', 'SIGINT']) {
		const port = await endedDriver('setInterval(() => {}, 1000);', (driver) => driver.kill(signal));
		assert.equal(await answers(port), false, signal);
	}
});
