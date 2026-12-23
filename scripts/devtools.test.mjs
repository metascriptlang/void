import { test } from 'node:test';
import assert from 'node:assert/strict';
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
