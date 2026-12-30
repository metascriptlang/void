// Void's web host views in headless Chrome over DevTools (tests/web/views.html): a view started on
// one canvas, stopped, then started on a second canvas in the same document. Each started view
// must show its clear colour (src/examples/webViews.ms); each stop must leave no animation frame
// scheduled and release the canvas's GL or WebGPU context. On WebGL2 the first view also loses its
// context and must draw again once the browser restores it.
import { inflateSync } from 'node:zlib';
import { openChrome, sleep } from './devtools.mjs';

const [baseUrl, ...backends] = process.argv.slice(2);

function lineOf(method, params) {
	if (method === 'Runtime.consoleAPICalled') return params.args.map((a) => a.value ?? a.description ?? '').join(' ');
	if (method === 'Runtime.exceptionThrown') {
		return `EXCEPTION ${params.exceptionDetails.text} ${params.exceptionDetails.exception?.description ?? ''}`;
	}
}

async function evaluate(s, expression) {
	const r = await s.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
	if (r.result?.exceptionDetails) throw new Error(r.result.exceptionDetails.exception?.description);
	return r.result?.result?.value;
}

// Chrome's screenshots are 8-bit, non-interlaced RGB or RGBA PNGs.
function decodePng(png) {
	let offset = 8;
	let width = 0;
	let channels = 0;
	const data = [];
	while (offset < png.length) {
		const length = png.readUInt32BE(offset);
		const kind = png.toString('latin1', offset + 4, offset + 8);
		const body = png.subarray(offset + 8, offset + 8 + length);
		if (kind === 'IHDR') {
			width = body.readUInt32BE(0);
			if (body[8] !== 8 || body[12] !== 0) throw new Error('screenshot is not an 8-bit progressive PNG');
			channels = { 2: 3, 6: 4 }[body[9]];
			if (!channels) throw new Error(`screenshot PNG colour type ${body[9]}`);
		} else if (kind === 'IDAT') data.push(body);
		offset += 12 + length;
	}
	const raw = inflateSync(Buffer.concat(data));
	const stride = width * channels;
	const rows = raw.length / (stride + 1);
	const out = Buffer.alloc(rows * stride);
	for (let y = 0; y < rows; y++) {
		const filter = raw[y * (stride + 1)];
		for (let x = 0; x < stride; x++) {
			const value = raw[y * (stride + 1) + 1 + x];
			const left = x >= channels ? out[y * stride + x - channels] : 0;
			const up = y > 0 ? out[(y - 1) * stride + x] : 0;
			const upLeft = y > 0 && x >= channels ? out[(y - 1) * stride + x - channels] : 0;
			let predicted = 0;
			if (filter === 1) predicted = left;
			else if (filter === 2) predicted = up;
			else if (filter === 3) predicted = (left + up) >> 1;
			else if (filter === 4) {
				const p = left + up - upLeft;
				const pa = Math.abs(p - left);
				const pb = Math.abs(p - up);
				const pc = Math.abs(p - upLeft);
				predicted = pa <= pb && pa <= pc ? left : pb <= pc ? up : upLeft;
			} else if (filter !== 0) throw new Error(`PNG filter ${filter}`);
			out[y * stride + x] = (value + predicted) & 255;
		}
	}
	return { width, channels, pixels: out };
}

async function centre(s, left) {
	const shot = await s.send('Page.captureScreenshot', {
		format: 'png', clip: { x: left + 100, y: 100, width: 1, height: 1, scale: 1 },
	});
	const { pixels } = decodePng(Buffer.from(shot.result.data, 'base64'));
	return [pixels[0], pixels[1], pixels[2]];
}

// src/examples/webViews.ms clears every view to (0.1, 0.4, 0.9).
const cleared = ([r, g, b]) => r <= 40 && Math.abs(g - 102) <= 8 && b >= 220;

// A js- backend is the --target=js build on the same browser API.
const api = (backend) => backend.replace(/^js-/, '');

const multisampled = {
	gl: (id) => `document.getElementById('${id}').getContext('webgl2').getContextAttributes().antialias`,
	wgpu: () => 'window.msaaTargets > 0',
};

// WebGL2 has no BGRA8 to draw into.
const drawable = { gl: ['rgba8'], wgpu: ['rgba8', 'bgra8'] };

const released = {
	gl: (id) => `document.getElementById('${id}').getContext('webgl2').isContextLost()`,
	wgpu: (id) => `(() => { try { document.getElementById('${id}').getContext('webgpu').getCurrentTexture();
		return false; } catch (e) { return true; } })()`,
};

async function run(backend) {
	const s = await chrome.newPage(lineOf);
	await s.send('Runtime.enable');
	const fail = (what) => { console.log(`FAIL ${backend} ${what}`); process.exitCode = 1; };
	try {
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/views.html` });
		await sleep(200);
		if (api(backend) === 'wgpu') {
			const adapter = await evaluate(s, `navigator.gpu ? navigator.gpu.requestAdapter().then((a) => !!a) : false`);
			if (!adapter) { console.log(`SKIP ${backend}: this Chrome hands WebGPU no adapter`); return; }
		}
		let ready = false;
		for (let waited = 0; waited < 30000 && !ready; waited += 100) {
			await sleep(100);
			ready = (await evaluate(s, 'window.voidReady === true')) === true;
		}
		if (!ready) return fail('Module.voidStart was never installed');

		for (const [id, left] of [['first', 0], ['second', 220]]) {
			await evaluate(s, `window.rafAtStart = window.rafCalls; window.stop = voidStart(place('${id}', ${left})); true`);
			// A WebGPU view starts once its device arrives, which SwiftShader takes seconds to hand out.
			let frames = 0;
			for (let waited = 0; waited < 30000 && frames < 10; waited += 100) {
				await sleep(100);
				frames = await evaluate(s, 'window.rafCalls - window.rafAtStart');
			}
			if (frames < 10) return fail(`${id} view ran ${frames} animation frames in 30 s`);
			const pixel = await centre(s, left);
			if (cleared(pixel)) console.log(`PASS ${backend} ${id} view shows its clear colour ${pixel}`);
			else fail(`${id} view shows ${pixel}, not its clear colour`);
			if (await evaluate(s, multisampled[api(backend)](id))) console.log(`PASS ${backend} ${id} view renders multisampled`);
			else fail(`${id} view renders at 1 sample`);
			if (api(backend) === 'gl' && id === 'first') {
				// A real loss: the browser takes the context away, gives it back, and the view draws again.
				await evaluate(s, `(() => { window.loseFirst = document.getElementById('first').getContext('webgl2')
					.getExtension('WEBGL_lose_context'); window.loseFirst.loseContext(); return true; })()`);
				await sleep(200);
				await evaluate(s, `window.loseFirst.restoreContext(); window.rafAtRestore = window.rafCalls; true`);
				let since = 0;
				for (let waited = 0; waited < 10000 && since < 10; waited += 100) {
					await sleep(100);
					since = await evaluate(s, 'window.rafCalls - window.rafAtRestore');
				}
				const again = await centre(s, left);
				if (since >= 10 && cleared(again)) console.log(`PASS ${backend} ${id} view draws again after a lost context is restored ${again}`);
				else fail(`${id} view shows ${again} ${since} animation frames after its lost context was restored`);
			}

			// The page's init, which starts the reads, runs once for all its views.
			for (const format of id === 'first' ? drawable[api(backend)] : []) {
				const said = () => s.logs.find((line) => line.startsWith(`views: ${format} target read back`));
				for (let waited = 0; waited < 10000 && !said(); waited += 100) await sleep(100);
				if (said()?.endsWith(' true')) console.log(`PASS ${backend} ${id} view reads a ${format} target back`);
				else fail(`${id} view did not read a ${format} target back: ${said() ?? 'nothing logged in 10 s'}`);
			}

			await evaluate(s, `window.stop(); window.rafAtStop = window.rafCalls; true`);
			await sleep(300);
			const after = await evaluate(s, 'window.rafCalls - window.rafAtStop');
			if (after === 0) console.log(`PASS ${backend} ${id} stop leaves no animation frame scheduled`);
			else fail(`${id} stop left ${after} animation frames requested in 300 ms`);
			if (await evaluate(s, released[api(backend)](id))) console.log(`PASS ${backend} ${id} stop releases the context`);
			else fail(`${id} stop still holds the canvas context`);
		}
		if (!backend.startsWith('js-')) {
			for (const font of ['default', 'loaded']) {
				if (s.logs.includes(`views: ${font} font measured true`)) console.log(`PASS ${backend} a view measures text in the ${font} font`);
				else fail(`a view did not measure text in the ${font} font: ${s.logs.filter((line) => line.startsWith('views:')).join('; ') || 'nothing logged'}`);
			}
			for (const picture of ['wide', 'phone']) {
				if (s.logs.includes(`views: ${picture} picture shown true`)) console.log(`PASS ${backend} a view shows the ${picture} picture`);
				else fail(`a view did not show the ${picture} picture: ${s.logs.filter((line) => line.includes('picture')).join('; ') || 'nothing logged'}`);
			}
		}
	} finally {
		for (const line of s.logs) {
			if (/^(EXCEPTION|Aborted|void)/.test(line) && !/wide20000.*it is drawn from/.test(line)) fail(`page logged: ${line}`);
		}
		await s.close();
	}
}

// Chrome on some Macs rejects requestDevice (docs/EMBED.md "Web"); voidStart must hand that to
// its caller and start no view.
async function refused(backend) {
	const s = await chrome.newPage(lineOf);
	await s.send('Runtime.enable');
	const fail = (what) => { console.log(`FAIL ${backend} refused device: ${what}`); process.exitCode = 1; };
	try {
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/views.html` });
		let ready = false;
		for (let waited = 0; waited < 30000 && !ready; waited += 100) {
			await sleep(100);
			ready = (await evaluate(s, 'window.voidReady === true')) === true;
		}
		if (!ready) return fail('Module.voidStart was never installed');
		await evaluate(s, `GPUAdapter.prototype.requestDevice = () => Promise.reject(new Error('Failed to create MTLSharedEvent'));
			window.rafAtStart = window.rafCalls;
			voidStart(place('refused', 0), (e) => { window.refusal = e.message; }); true`);
		let refusal = null;
		for (let waited = 0; waited < 10000 && refusal === null; waited += 100) {
			await sleep(100);
			refusal = await evaluate(s, 'window.refusal ?? null');
		}
		if (refusal && refusal.includes('Failed to create MTLSharedEvent')) console.log(`PASS ${backend} refused device reaches onError: ${refusal}`);
		else fail(`onError got ${refusal}`);
		const frames = await evaluate(s, 'window.rafCalls - window.rafAtStart');
		if (frames === 0) console.log(`PASS ${backend} refused device starts no view`);
		else fail(`${frames} animation frames requested`);
		await evaluate(s, `voidStart(place('unhandled', 220)); true`);
		await sleep(500);
		if (s.logs.some((line) => line.startsWith('void: this browser gave no WebGPU device'))) console.log(`PASS ${backend} refused device without onError is logged`);
		else fail('nothing logged without onError');
	} finally {
		await s.close();
	}
}

// tests/web/textFocus.ms: a copy from a key event leaves the hidden textarea, the one an IME composes
// into, focused, and the app hears of no focus change; a blur of the window itself still reaches it.
// While another field of the page has the focus the app hears no key and no paste, and is told so.
async function typing(backend) {
	const s = await chrome.newPage(lineOf);
	await s.send('Runtime.enable');
	await s.send('Emulation.setFocusEmulationEnabled', { enabled: true });
	await s.send('Browser.grantPermissions', { origin: baseUrl, permissions: ['clipboardReadWrite'] });
	const says = (what, right, found) => {
		if (right) console.log(`PASS ${backend} ${what}`);
		else { console.log(`FAIL ${backend} ${what}: ${found}`); process.exitCode = 1; }
	};
	const heard = (from) => s.logs.slice(from).filter((line) => line.startsWith('typing:')).join(', ');
	const press = (type, key, code, modifiers) => s.send('Input.dispatchKeyEvent', {
		type, key, code: `Key${key.toUpperCase()}`, windowsVirtualKeyCode: code, modifiers,
	});
	const click = async () => {
		for (const type of ['mousePressed', 'mouseReleased']) {
			await s.send('Input.dispatchMouseEvent', { type, x: 100, y: 100, button: 'left', clickCount: 1 });
		}
		await evaluate(s, `new Promise((done) => setTimeout(done, 0))`);
	};
	try {
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/textFocus.html` });
		for (let waited = 0; waited < 30000 && !s.logs.includes('typing: ready'); waited += 100) await sleep(100);
		if (!s.logs.includes('typing: ready')) return says('typing page starts', false, s.logs.join('; '));
		await evaluate(s, `window.composing = document.activeElement; true`);
		const start = await evaluate(s, `document.activeElement.tagName`);
		says('text input focuses the hidden textarea', start === 'TEXTAREA', start);

		const copy = s.logs.length;
		await press('rawKeyDown', 'c', 67, 2);
		const after = await evaluate(s, `document.activeElement === window.composing ? 'kept' : document.activeElement.tagName`);
		says('a copy keeps the focus of the hidden textarea', after === 'kept', after);
		says('a copy tells the app of no focus change', heard(copy) === '', heard(copy));
		const text = await evaluate(s, `navigator.clipboard.readText()`);
		says('a copy reaches the clipboard', text === 'copied', text);
		await press('keyUp', 'c', 67, 2);

		await evaluate(s, `window.kept = []; addEventListener('keydown', (e) => window.kept.push(e.key + ' ' + e.defaultPrevented)); true`);
		for (const [key, code, modifiers] of [['s', 83, 2], ['s', 83, 4], ['k', 75, 2]]) {
			await press('rawKeyDown', key, code, modifiers);
			await press('keyUp', key, code, modifiers);
		}
		const kept = await evaluate(s, `window.kept.join(', ')`);
		says('a chord the app takes stays from the browser, and another reaches it', kept === 's true, s true, k false', kept);
		const typed = s.logs.length;
		await s.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65, text: 'a' });
		await press('keyUp', 'a', 65, 0);
		await evaluate(s, 'true');
		says('a key the app leaves still types', heard(typed) === 'typing: char, typing: key 65 up', heard(typed));

		await press('rawKeyDown', 'b', 66, 0);
		const blur = s.logs.length;
		await evaluate(s, `window.dispatchEvent(new FocusEvent('blur')); true`);
		says('a blur of the window releases the held key and is told', heard(blur) === 'typing: key 66 up, typing: unfocused', heard(blur));
		await evaluate(s, `window.dispatchEvent(new FocusEvent('focus')); true`);

		const stroke = async () => { await press('rawKeyDown', 'b', 66, 0); await press('keyUp', 'b', 66, 0); await evaluate(s, 'true'); };
		await press('rawKeyDown', 'b', 66, 0);
		const left = s.logs.length;
		await evaluate(s, `document.getElementById('field').focus(); true`);
		says('a field of the page that takes the focus releases the held key and is told', heard(left) === 'typing: key 66 up, typing: unfocused', heard(left));
		const beside = s.logs.length;
		await stroke();
		await evaluate(s, `document.getElementById('field').dispatchEvent(new ClipboardEvent('paste', { bubbles: true, clipboardData: new DataTransfer() })); true`);
		says('a key and a paste of that field stay in it', heard(beside) === '', heard(beside));

		const back = s.logs.length;
		await click();
		await stroke();
		says('a click on the canvas takes the keyboard back', heard(back) === 'typing: focused, typing: key 66 up', heard(back));

		await evaluate(s, `document.getElementById('gone').focus(); true`);
		const removed = s.logs.length;
		await evaluate(s, `document.getElementById('gone').remove(); true`);
		await stroke();
		says('a focused field the page removes gives the keyboard back', heard(removed) === 'typing: focused, typing: key 66 up', heard(removed));

		await press('rawKeyDown', 't', 84, 0);
		await press('keyUp', 't', 84, 0);
		await evaluate(s, `document.getElementById('field').focus(); true`);
		const plain = s.logs.length;
		await click();
		await stroke();
		const at = await evaluate(s, `document.activeElement.tagName`);
		says('a click takes the keyboard back with text input off', heard(plain) === 'typing: focused, typing: key 66 up' && at === 'BODY', `${heard(plain)}, focus on ${at}`);
	} finally {
		await s.close();
	}
}

// tests/web/textFocus.ms again, its canvas 200 wide at 8,8 of a page 640 x 480: a button that went down
// on it is heard until it is let go, wherever that is, and a mouse it does not hold is not.
async function dragging(backend) {
	const s = await chrome.newPage(lineOf);
	await s.send('Runtime.enable');
	// Chrome on macOS locks the mouse for the tab in front alone, and answers another with WrongDocumentError.
	await s.send('Page.bringToFront');
	const mouse = async (type, x, y, button = 'left', buttons = type === 'mouseReleased' ? 0 : 1) => {
		await s.send('Input.dispatchMouseEvent', { type, x, y, button, buttons, clickCount: type === 'mouseMoved' ? 0 : 1 });
	};
	const heard = async (what, wanted, act) => {
		const from = s.logs.length;
		await act();
		await sleep(150);
		const found = s.logs.slice(from).filter((line) => /^(mouse:|EXCEPTION)/.test(line)).map((line) => line.replace('mouse: ', '')).join(', ');
		if (found === wanted) console.log(`PASS ${backend} ${what}`);
		else { console.log(`FAIL ${backend} ${what}: ${found}`); process.exitCode = 1; }
	};
	try {
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/textFocus.html` });
		for (let waited = 0; waited < 30000 && !s.logs.includes('typing: ready'); waited += 100) await sleep(100);
		await mouse('mouseMoved', 108, 108, 'none', 0);
		await sleep(150);
		await heard('a drag goes on outside the canvas and the window, and ends where the button is let go',
			'down 100 100, move 292 100, move 100 592, up 100 592, leave', async () => {
				await mouse('mousePressed', 108, 108);
				await mouse('mouseMoved', 300, 108);
				await mouse('mouseMoved', 108, 600);
				await mouse('mouseReleased', 108, 600);
			});
		await heard('a mouse that holds nothing is not heard outside', '', async () => {
			await mouse('mouseMoved', 300, 108, 'none', 0);
			await mouse('mousePressed', 400, 108);
			await mouse('mouseReleased', 400, 108);
		});
		await heard('a drag that comes back leaves nothing', 'enter, move 100 100, down 100 100, move 292 100, move 90 90, up 90 90', async () => {
			await mouse('mouseMoved', 108, 108, 'none', 0);
			await mouse('mousePressed', 108, 108);
			await mouse('mouseMoved', 300, 108);
			await mouse('mouseMoved', 98, 98);
			await mouse('mouseReleased', 98, 98);
		});
		await mouse('mousePressed', 108, 108, 'right', 2);
		await mouse('mouseReleased', 108, 108, 'right', 0);
		await sleep(300);
		const locked = await evaluate(s, `document.pointerLockElement?.id ?? 'nothing'`);
		if (locked === 'canvas') console.log(`PASS ${backend} a press may still lock the mouse`);
		else { console.log(`FAIL ${backend} a press that locks the mouse locked ${locked}`); process.exitCode = 1; }
		const pressed = s.logs.length;
		await mouse('mousePressed', 108, 108);
		await mouse('mouseReleased', 108, 108);
		await sleep(150);
		const under = s.logs.slice(pressed).filter((line) => /^(mouse: (down|up)|EXCEPTION)/.test(line)).map((line) => line.split(' ').slice(0, 2).join(' ')).join(', ');
		if (under === 'mouse: down, mouse: up') console.log(`PASS ${backend} a locked mouse still presses`);
		else { console.log(`FAIL ${backend} a press with the mouse locked: ${under}`); process.exitCode = 1; }
	} finally {
		await s.close();
	}
}

// A page the browser gives no animation frame: the window of tests/web/textFocus.ms still runs its init
// and draws its first frame, and a view still starts, once the default font and the device are there.
async function starting(backend) {
	const says = (what, right, found) => {
		if (right) console.log(`PASS ${backend} ${what}`);
		else { console.log(`FAIL ${backend} ${what}: ${found}`); process.exitCode = 1; }
	};
	const open = async (page) => {
		const s = await chrome.newPage(lineOf);
		await s.send('Runtime.enable');
		await s.send('Page.enable');
		await s.send('Page.addScriptToEvaluateOnNewDocument', { source: `window.requestAnimationFrame = () => 1; window.contexts = 0;
			const { getContext } = HTMLCanvasElement.prototype;
			HTMLCanvasElement.prototype.getContext = function (...asked) { window.contexts++; return getContext.apply(this, asked); };` });
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/${page}` });
		return s;
	};
	const until = async (done) => {
		for (let waited = 0; waited < 30000 && !(await done()); waited += 100) await sleep(100);
	};
	const window = await open('textFocus.html');
	try {
		const inits = () => window.logs.filter((line) => line === 'typing: ready').length;
		await until(() => inits() > 0);
		await sleep(300);
		says('a window runs its init once before any animation frame', inits() === 1, `${inits()} times; ${window.logs.join('; ')}`);
		const pixel = inits() > 0 ? await centre(window, 8) : [];
		says('a window draws its first frame before any animation frame', cleared(pixel), pixel);
	} finally {
		await window.close();
	}
	const view = await open('views.html');
	try {
		await until(() => evaluate(view, 'window.voidReady === true'));
		await evaluate(view, `voidStart(place('early', 0)); true`);
		await until(() => evaluate(view, 'window.contexts > 0'));
		const contexts = await evaluate(view, 'window.contexts');
		says('a view starts before any animation frame', contexts > 0, view.logs.join('; '));
	} finally {
		await view.close();
	}
}

// holdFirstFrame on a page: the window of tests/web/textFocus.ms runs its frames while held, with the page
// behind the canvas to be seen, and is seen itself once let go, under the opacity the page had given it.
async function holding(backend) {
	const says = (what, right, found) => {
		if (right) console.log(`PASS ${backend} ${what}`);
		else { console.log(`FAIL ${backend} ${what}: ${found}`); process.exitCode = 1; }
	};
	const s = await chrome.newPage(lineOf);
	try {
		await s.send('Runtime.enable');
		await s.send('Page.enable');
		await s.send('Page.addScriptToEvaluateOnNewDocument', { source: 'window.holds = 1;' });
		await s.send('Page.navigate', { url: `${baseUrl}/${backend}/textFocus.html` });
		for (let waited = 0; waited < 30000 && !s.logs.includes('typing: three frames'); waited += 100) await sleep(100);
		const behind = await centre(s, 8);
		says('frames run while the first is held, and the page behind it is seen', s.logs.includes('typing: three frames') && behind.slice(0, 3).join() === '255,255,255', `${behind}; ${s.logs.join('; ')}`);
		await evaluate(s, `window.holds = 0; new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done(true))))`);
		const shown = await centre(s, 8);
		const opacity = await evaluate(s, `document.getElementById('canvas').style.opacity`);
		says('a window is seen once its first frame is let go', cleared(shown) && opacity === '', `${shown}, opacity ${opacity}`);
	} finally {
		await s.close();
	}
}

// Headless Chrome on macOS hands out neither WebGL2 nor a WebGPU adapter on the GPU; both
// come up on SwiftShader.
const chrome = await openChrome('views', [
	'--force-device-scale-factor=1', '--window-size=640,480',
	'--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--enable-unsafe-webgpu',
]);
try {
	for (const backend of backends) await run(backend);
	for (const backend of backends) await starting(backend);
	for (const backend of backends) await holding(backend);
	for (const backend of backends) await typing(backend);
	for (const backend of backends) await dragging(backend);
	for (const backend of backends.filter((b) => api(b) === 'wgpu')) await refused(backend);
} catch (error) {
	console.log(`FAIL webViews: ${error.message}`);
	process.exitCode = 1;
} finally {
	await chrome.close();
}
