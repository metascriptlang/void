// Loaded before every implementation's code. It times each requestAnimationFrame callback, so the
// same clock measures every library without touching its loop: CPU is the time spent in the
// callbacks of one frame, interval the time between two frames. window.benchResult holds the
// summary once WARMUP + FRAMES frames, or the scene's phases, ran.
(() => {
	const { warmup: WARMUP, frames: FRAMES, region, phases: PHASES } = window.benchSpan;
	const LAST = PHASES > 0 ? Infinity : WARMUP + FRAMES;
	const raf = window.requestAnimationFrame.bind(window);
	const frames = [];
	let current = null;
	let firstFrameMs = null;
	let firstSceneMs = null;
	let probedMs = 0;
	let seen = 0;
	let last = null;
	window.benchResult = null;
	window.benchErrors = [];
	window.benchProgress = () => ({ frames: frames.length, seen, warm: frames.length >= WARMUP, cpuMedianMs: frames.length ? median(frames.map((f) => f.cpu)) : null });
	window.addEventListener('error', (e) => window.benchErrors.push(String(e.error?.stack ?? e.message)));
	window.addEventListener('unhandledrejection', (e) => window.benchErrors.push(String(e.reason?.stack ?? e.reason)));
	const median = (v) => { const s = [...v].sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; };
	const p95 = (v) => { const s = [...v].sort((a, b) => a - b); return s[Math.min(s.length - 1, Math.floor(s.length * 0.95))]; };
	function span(from, to) {
		const measured = frames.slice(from + WARMUP, to);
		const cpu = measured.map((f) => f.cpu);
		const interval = measured.slice(1).map((f, i) => f.t - measured[i].t);
		return { cpuMedianMs: median(cpu), cpuP95Ms: p95(cpu), intervalMedianMs: median(interval), intervalP95Ms: p95(interval) };
	}
	// A scene of phases says on the console when each one ends; every phase warms up on its own first frames.
	// It also says each measured frame's own time, which is its CPU: GPUI draws outside the callbacks timed below.
	// Void gives the total in ms after a 0, GPUI mutation, draw and present in ns (tests/bench/gpuiParity/compare.py).
	// Its interval is the time between two of those lines, because GPUI may let display frames pass between two of its own.
	const phases = [];
	let own = [];
	let ownAt = [];
	function ownMs(line) {
		const words = String(line).split(' ');
		if (words[0] !== 'SAMPLE') return null;
		return words[2] === '0' ? Number(words[7]) : (Number(words[5]) + Number(words[6]) + Number(words[7])) / 1e6;
	}
	if (PHASES > 0) {
		const log = console.log.bind(console);
		console.log = (...line) => {
			log(...line);
			const ms = ownMs(line[0]);
			if (ms !== null) { own.push(ms); ownAt.push(performance.now()); return; }
			const done = /^PHASE_DONE \S+ (\S+)/.exec(line[0]);
			if (done === null) return;
			if (own.length === 0) throw new Error(`phase ${done[1]} gave no SAMPLE line`);
			const interval = ownAt.slice(1).map((at, i) => at - ownAt[i]);
			phases.push({ name: done[1], cpuMedianMs: median(own), cpuP95Ms: p95(own), intervalMedianMs: median(interval), intervalP95Ms: p95(interval) });
			own = [];
			ownAt = [];
			if (phases.length === PHASES) setTimeout(finish);
		};
	}
	function finish() {
		window.benchResult = {
			firstFrameMs, firstSceneMs, ...(PHASES > 0 ? { phases } : span(0, LAST)),
			jsHeapMB: performance.memory ? performance.memory.usedJSHeapSize / 1048576 : null,
			isolated: self.crossOriginIsolated,
		};
	}
	// The scene is on the canvas once the region holds two colours, since a page that waits for its picture only clears.
	// The page is read before the browser takes the frame, when a canvas that keeps nothing still holds it.
	const small = region ? new OffscreenCanvas(Math.ceil(region.w / 4), Math.ceil(region.h / 4)).getContext('2d', { willReadFrequently: true }) : null;
	function sceneDrawn() {
		const canvas = document.querySelector('canvas');
		if (canvas === null || canvas.width < region.x + region.w || canvas.height < region.y + region.h) return false;
		const { width, height } = small.canvas;
		small.drawImage(canvas, region.x, region.y, region.w, region.h, 0, 0, width, height);
		const { data } = small.getImageData(0, 0, width, height);
		for (let i = 4; i < data.length; i += 4) {
			for (let c = 0; c < 3; c++) if (Math.abs(data[i + c] - data[c]) > 48) return true;
		}
		return false;
	}
	window.requestAnimationFrame = (callback) => raf((t) => {
		if (last !== t) { last = t; seen++; }
		if (current === null || current.t !== t) {
			if (frames.length >= LAST) { if (window.benchResult === null) finish(); }
			else { current = { t, cpu: 0 }; frames.push(current); }
		}
		const started = performance.now();
		try { callback(t); } finally {
			const ended = performance.now();
			if (current !== null && current.t === t) current.cpu += ended - started;
			if (firstFrameMs === null) firstFrameMs = ended;
			if (small !== null && firstSceneMs === null) {
				if (sceneDrawn()) firstSceneMs = ended - probedMs;
				probedMs += performance.now() - ended;
			}
		}
	});
})();
