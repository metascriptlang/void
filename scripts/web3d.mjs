// Runs void3d's readback checks in headless Chrome over DevTools: one page per run, the run's
// VOID_* settings in the query (tests/integration/web/runner3d.html puts them in ENV), its verdict
// the window.voidDone the capture library sets (tests/capture/capture.c voidCaptureExit).
import { openChrome, sleep } from './devtools.mjs';

const [baseUrl, ...runs] = process.argv.slice(2);
const runTimeoutMs = 60000;
const exceptionGraceMs = 1000;

function lineOf(method, params) {
	if (method === 'Runtime.consoleAPICalled') return params.args.map((a) => a.value ?? '').join(' ');
	if (method === 'Log.entryAdded') return `BROWSER ${params.entry.text}`;
	if (method === 'Runtime.exceptionThrown') {
		return `EXCEPTION ${params.exceptionDetails.text} ${params.exceptionDetails.exception?.description ?? ''}`;
	}
}

// A run is name or name:VOID_SETTING=value; name@wgpu runs the WebGPU build instead of WebGL2.
async function run(spec) {
	const [head, setting] = spec.split(':');
	const [name, backend = 'gl'] = head.split('@');
	const query = `VOID_PROGRAM=${name}` + (setting ? `&${setting}` : '');
	const began = Date.now();
	const s = await chrome.newPage(lineOf);
	await s.send('Runtime.enable');
	await s.send('Log.enable');
	await s.send('Page.navigate', { url: `${baseUrl}/${backend}/runner3d.html?${query}` });
	let done = null;
	let threwAt = null;
	while (done === null && Date.now() - began < runTimeoutMs && (threwAt === null || Date.now() - threwAt < exceptionGraceMs)) {
		await sleep(100);
		done = await s.evaluate('window.voidDone');
		if (done === undefined) done = null;
		if (threwAt === null && s.logs.some((line) => line.startsWith('EXCEPTION '))) threwAt = Date.now();
	}
	for (const line of s.logs) {
		if (process.env.VOID_WEB3D_LOGS || /^(PASS|FAIL|EXCEPTION|webgpu: )/.test(line)) console.log(`${spec}\t${line}`);
	}
	if (done === null) console.log(`RUN ${spec} gave no verdict in ${Date.now() - began} ms`);
	else console.log(`RUN ${spec} exited ${done} in ${Date.now() - began} ms`);
	const failed = s.logs.some((line) => /^FAIL /.test(line)
		|| (/^EXCEPTION /.test(line) && line !== 'EXCEPTION Uncaught ExitStatus'));
	const passed = done === 0 && !failed && s.logs.some((line) => /^PASS /.test(line));
	console.log(`RESULT ${spec} ${passed ? 'PASS' : 'FAIL'}`);
	if (!passed) process.exitCode = 1;
	await s.close();
}

const chrome = await openChrome('web3d', ['--force-device-scale-factor=1', '--window-size=1024,768']);
try {
	for (const spec of runs) await run(spec);
} finally {
	await chrome.close();
}
